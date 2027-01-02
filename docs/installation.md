# Installation and deployment

[中文](installation.zh.md) · [English](installation.md)

AgentRing has three moving parts: the macOS app (which hosts the local service),
the agent integrations, and the ESP32-C3 ring. There is no separate Node daemon.
The repo also ships an optional LaunchAgent installer (`npm run install:app`) for
the direct-download build; the App Store build and a normal launch do not need it.

| Component | Runs on | Purpose |
|---|---|---|
| AgentRing.app | Mac | Menu-bar UI, embedded HTTP/TCP service, renderer, settings and preview |
| Agent integrations | Mac | Report agent activity to `127.0.0.1:7801` |
| ESP32-C3 ring | LAN | The physical LED display (default 24 LEDs) |

For daily use see [Using AgentRing](usage.md); for the config and HTTP reference
see [Configuration](configuration.md).

## Requirements

- macOS 14 or newer.
- Xcode 27 / Swift 6 and the Xcode command line tools for the app build.
- Python 3 with Pillow for the app icon (`python3 -m pip install pillow`).
- For firmware: Arduino IDE 2.x with **esp32 by Espressif 3.x**, or an
  `arduino-cli` with the same core.
- Hardware: ESP32-C3 board, 24 × WS2812B ring (default; 1–300 LEDs as a ring or
  strip are supported), 5 V supply, wiring as described in [Hardware](hardware.md).

Node.js 22+ is **not** required to run AgentRing. It is only used by the
developer scripts: the Codex / Claude / WorkBuddy hook installers, `install:app`,
`version:sync` / `version:check`, `build:firmware`, `tools/ring-ascii.mjs` and the
DSH plugin tests.

```sh
git clone <repo-url> AgentRing
cd AgentRing
swift test --package-path macos/AgentRingCore
```

## 1. Build and run the app

```sh
./macos/build.sh
cp -R dist/AgentRing.app /Applications/
open /Applications/AgentRing.app
```

The app is a menu-bar utility (`LSUIElement`), so it has no Dock icon. It starts
the embedded service on launch:

- HTTP API on `127.0.0.1:7801` (loopback only)
- raw frame stream on `0.0.0.0:7802` (LAN; the ring connects here)
- Bonjour advertisement `_agentring._tcp` so the ring can find the Mac
- config/state/pairing persistence and the frame renderer (3 bytes per LED)

If the menu-bar icon is hidden, allow AgentRing in macOS **System Settings → Menu
Bar** and in menu-bar managers such as Thaw, Bartender or Ice. The settings
window opens with `⌘,` or from the menu-bar menu.

The build is ad-hoc signed. That is fine for a locally built app; distributing a
binary to other Macs needs Developer ID signing and notarization.

Verify the service:

```sh
curl -s http://127.0.0.1:7801/health | python3 -m json.tool
# ok: true, version, sessions, frames, streamClients, streamFrames, rings
```

The app's sidebar should show **Service connected**; **General** shows the same
service and ring state.

### Config and state

The embedded service uses `~/.agentring/` when it already exists (the legacy
location), otherwise `~/Library/Application Support/AgentRing/`:

| Path | Purpose |
|---|---|
| `config.json` | Display/layout/motion/source configuration (v3) |
| `state.json` | Last sessions, restored after a restart |
| `rings.json` | Paired rings, their secrets and the revoke list |
| `identity.json` | This Mac's `host_id` (UUID v4) |
| `hook.sh` / `hook.log` | Shared hook shim installed by the Codex/Claude/WorkBuddy installers, and its log |

When the shim is run straight from the checkout it writes `hook.log` next to the
script in `scripts/` instead.

There is no `daemon.log` anymore. Use **Console.app** or the app's terminal
output for service logs.

The HTTP server accepts loopback clients only; the raw TCP stream is reachable
from the LAN. There is no authentication or TLS, so keep port 7802 inside a
trusted network. See [SECURITY.md](../SECURITY.md).

## 2. Connect agents

![Sources page](images/settings-sources.png)

Open the **Sources** page. It detects installed tools and reads whether the
AgentRing bridge is present. Hook installation is currently a repo command; the
app does not run installers from its sandbox.

### DeepSeek Harness

The DSH plugin is a local bundle in this checkout:

```sh
dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"
```

Restart DSH, or toggle the bundle off/on in **Plugins**. The Sources page should
report **Wired** for DeepSeek Harness. Verify the event path with:

```sh
curl -s http://127.0.0.1:7801/state
```

Use the profile that your DSH app actually runs (`desktop` for the desktop app).

### Codex

```sh
npm run install:codex       # node scripts/install-codex-hooks.mjs
npm run uninstall:codex
```

The installer copies the shared shim to `~/.agentring/hook.sh`, merges the seven
AgentRing hook events into `~/.codex/hooks.json`, backs up the file first and
leaves other hooks alone. Codex may ask once for hook trust on the next run;
approve it. The hooks only fire for locally executed tasks; cloud tasks run on
the remote side and never call local hooks.

### Claude Code

```sh
npm run install:claude      # node scripts/install-claude-hooks.mjs
npm run uninstall:claude
```

The installer merges into `~/.claude/settings.json`, keeps existing hooks
(including other integrations such as CodeIsland), writes a timestamped backup
and is idempotent. Claude Code may ask once to trust the new hooks.

Claude Code reports start/running/waiting/done and failed turns through
`StopFailure`, so the red error state works for Claude sessions too.

### WorkBuddy

```sh
npm run install:workbuddy  # node scripts/install-workbuddy-hooks.mjs
npm run uninstall:workbuddy
```

The installer copies the shared shim to `~/.agentring/hook.sh`, merges seven
WorkBuddy hook events (`SessionStart`, `UserPromptSubmit`, `PreToolUse`,
`PostToolUse`, `Notification`, `Stop`, `SessionEnd`) into
`~/.workbuddy/settings.json` (WorkBuddy desktop) and `~/.codebuddy/settings.json`
(CodeBuddy IDE), backs up the files first and leaves other hooks
alone. WorkBuddy uses Claude-compatible hook payloads, so its activity shows up
as the orange `WorkBuddy` source on the ring and Sources page; it may ask once
to trust the new hooks.

### Other agents

Any tool that can run a local command can report events:

```sh
curl -sS -X POST 'http://127.0.0.1:7801/ingest?source=myagent' \
  -H 'content-type: application/json' \
  -d '{"event":"thinking","session_id":"demo","cwd":"/tmp/demo","tool":"bash"}'
```

`event` is one of `session-start`, `turn-start`, `thinking`, `tool-start`,
`tool-end`, `waiting`, `turn-end`, `error`, `session-end` or `control` (liveness).
For `tool-start`, an optional `kind` (`edit` / `write` / `apply_patch` etc.) marks
the session as `editing`; when it is omitted the service classifies the `tool`
name. Use a `source` that already exists under `sources` in the config to get its
colour and a switch on the Sources page; an unknown source still renders with the
default colour. Events are loopback-only, so the adapter must run on the same
Mac. See [Configuration](configuration.md#configuration-groups).

## 3. Build and provision the ring

The fastest path for a blank board is the [web flasher](https://ainx.ink/agentring/flash/):
open it in Chrome or Edge, connect the controller over USB-C and install the
released firmware. Build from source below only when you are changing the
firmware itself.

Wire the board and ring as described in [Hardware](hardware.md): ring DIN to
**GPIO10**, common ground, 5 V for the ring, 330 Ω in series and a level shifter
if needed.

Compile and flash (Arduino IDE 2.x or its bundled CLI):

```sh
CLI="/Applications/Arduino IDE.app/Contents/Resources/app/lib/backend/resources/arduino-cli"
FQBN="esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs"

"$CLI" compile --fqbn "$FQBN" firmware/esp32/agentring_ring
"$CLI" upload  -p /dev/cu.usbmodemXXXX --fqbn "$FQBN" firmware/esp32/agentring_ring
```

On first boot the board starts a setup AP `AgentRing-<ring_id>` (8 hex characters, channel 6) with a
captive portal at `http://192.168.4.1/`. Pick the 2.4 GHz network, confirm the
LED shape and pixel count (default 24 / ring), save, and the portal closes. The
app reads both from the ring's stream hello, so the preview and the hardware
stay in step. Serial fallback at 115200:

```text
wifi            serial provisioning
wifi portal     start the setup AP again
wifi status     show SSID / IP / RSSI / MAC
wifi clear      erase saved Wi-Fi
pair            show pairing state
pair clear      clear pairing and restart
geometry        show pixel count and shape
geometry 60 strip   set 1–300 pixels, ring or strip (persisted in NVS)
info            LED pin/count/shape, frame interval, Wi-Fi state, portal URL
reboot
```

The ring discovers the service over mDNS (`_agentring._tcp`) and picks a
same-subnet IPv4. If discovery is unreliable, set a static address:

```c
// firmware/esp32/agentring_ring/config.h
#define AGENTRING_HOST "192.168.1.20"
```

The ring and the Mac must share a subnet, and the Mac firewall must allow the
ring to reach TCP `7802` and mDNS. Verify:

```sh
curl -s http://127.0.0.1:7801/health | python3 -m json.tool
# streamClients: 1, streamFrames grows ~30/s, streamLastFrameFrom = ring IP
```

The ring's row in **General → Ring** shows its IP and the live stream fps; the
card falls back to a **Connection** row only when no ring is paired yet.

### Pairing the ring

From firmware 0.10.0 on, a ring is paired with a Mac explicitly once; firmware
older than 0.10.0 sends no pairing hello and still receives frames without
pairing.

1. Update the app on the Mac first, then bring the ring online and update it
   through **General → Ring → Check & update firmware…** (or the **Firmware
   update** section: **Check for updates**, then **Update firmware**). Until it
   is updated, an old ring keeps receiving frames and is shown as a legacy
   entry.
2. Open **General → Ring → Pair a ring…** for a two-minute window; the ring
   breathes blue and appears as a candidate. Pick it and click **Pair**; the ring
   blinks white three times when done.
3. Several Macs and rings each pair with their own counterpart and do not
   cross-talk. To hand a ring to a new owner, use **Forget this ring…** in the
   app, or unplug and replug it three times within ten seconds.

Prerequisites: the Mac and the ring share a broadcast domain, mDNS multicast is
allowed and AP client isolation is off (common on enterprise/guest Wi-Fi; with it
on, discovery fails). Protocol and troubleshooting:
[Ring pairing protocol](pairing.md).

## 4. Verification checklist

- [ ] `curl /health` reports `ok: true`, a version and a growing `streamFrames`.
- [ ] The sidebar shows **Service connected** and **Ring connected**.
- [ ] **General → Ring** lists the paired ring; after pairing the ring blinks white three times and starts receiving frames.
- [ ] **Sources** shows at least one **Wired** for the agents you use.
- [ ] **Preview** lists sessions and the ring shows their colours/motion.
- [ ] **Lighting → States** previews an effect on both the screen and the physical ring.
- [ ] The menu-bar item shows the active count and attention icons.

## 5. Upgrade

```sh
git pull
swift test --package-path macos/AgentRingCore
./macos/build.sh
# quit AgentRing first
cp -R dist/AgentRing.app /Applications/
open /Applications/AgentRing.app
```

There is no daemon to restart; quitting and reopening the app restarts the
embedded service. Hooks and the DSH plugin are independent of the app build;
restart DSH if you updated the plugin. Back up `~/.agentring/config.json` before
a cross-minor upgrade if you have custom colours.

## 6. Uninstall

```sh
node scripts/install-claude-hooks.mjs --uninstall     # if installed
node scripts/install-codex-hooks.mjs --uninstall      # if installed
node scripts/install-workbuddy-hooks.mjs --uninstall  # if installed
node scripts/install-app.mjs --uninstall              # if launchd autostart was installed
rm -rf /Applications/AgentRing.app
rm -rf ~/.agentring                                   # config, state, rings, identity, hook shim
```

Quit the app first. Removing `~/Library/Application Support/AgentRing/` is only
needed if that path was used instead of `~/.agentring/`. The hook installers only
remove their own entries from `~/.codex/hooks.json`, `~/.claude/settings.json`,
`~/.workbuddy/settings.json` and `~/.codebuddy/settings.json`; leave that step to
`--uninstall` so other hooks survive.

## Troubleshooting

- **Service offline in the app**: another process may hold 7801/7802. Check with
  `lsof -nP -iTCP:7801 -sTCP:LISTEN` and `lsof -nP -iTCP:7802 -sTCP:LISTEN`;
  quit the other app (or a second AgentRing instance). **Restart service** in the
  menu or **General** restarts the embedded service in place.
- **Ring online but no sessions**: test `/ingest` with the curl above, then check
  the source adapter. The service is local to the app process.
- **Ring not discovered**: confirm `dns-sd -B _agentring._tcp local.` sees
  `AgentRing`; allow local network access for the app; or set `AGENTRING_HOST`.
- **Hooks not firing**: check `~/.agentring/hook.log`; Codex may need hook trust.
- **Logs**: run the app from a terminal to see `NSLog` output, or use Console.app
  and filter by `AgentRing`.
