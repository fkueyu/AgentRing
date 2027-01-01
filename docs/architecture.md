# Architecture

[中文](architecture.zh.md) · [English](architecture.md)

AgentRing has one job: turn local agent activity into a small, legible light
signal. The state machine, renderer and local API all live in the macOS app, so
the path from an agent event to the LEDs stays short and has one owner.

## Components

| Component | Path | Responsibility |
|---|---|---|
| Core | `macos/AgentRingCore/` | State machine, v3 config, 72-byte frame renderer, tests |
| Embedded service | `macos/Sources/AgentRing/EmbeddedService.swift` | HTTP 7801, TCP 7802, persistence, Bonjour, preview |
| macOS app | `macos/Sources/AgentRing/` | Menu-bar UI, preview, session list, display settings, ring health |
| DSH plugin | `packages/dsh-plugin/` | Translate DeepSeek Harness events into `/ingest` events |
| Hook shim | `scripts/agentring-hook.sh` | Forward Codex / Claude hook payloads to `/ingest` |
| Firmware | `firmware/esp32/agentring_ring/` | Wi-Fi provisioning, mDNS, TCP frame stream, WS2812 output |

There is no external daemon, no `daemon/` directory and no launchd job.

## Data flow

```text
DSH plugin ── HTTP POST /ingest ──┐
Codex/Claude hooks ── curl ───────┤
                                  ▼
                    AgentRing.app (Swift)
                    RingStateStore → FrameRenderer
                          │              │
                          │              ├─→ in-app preview /frame
                          │              └─→ TCP 7802 (72B @30fps) → ESP32-C3
                          └─→ /state, /config, /sources, /health
```

The app is the only renderer. The preview and the firmware both read the same
`FrameRenderer.render` bytes (the app over HTTP `/frame`, the ring over the TCP
stream), so a UI change cannot drift from the physical ring at the algorithm
level. The preview adds glow/opacity presentation on screen; the strip receives
raw 8-bit RGB.

## State model

`macos/AgentRingCore/Sources/AgentRingCore/RingStateStore.swift` exposes the
daemon-compatible vocabulary:

```text
session-start | turn-start | thinking | tool-start | tool-end
waiting | turn-end | error | session-end | control
```

A record is keyed by `source:sessionId` (falling back to cwd) and contains
`source`, `sessionId`, `cwd`, `label`, `tool`, `state`, `since`, `updated` and
`ended`. `snapshot()` applies the time-based transitions:

- `done` becomes `idle` after `doneHoldSeconds` (8 s default).
- A working session (`thinking` / `tool` / `editing`) with no event for
  `staleMinutes` (10 min default) degrades to `idle`; `waiting` is exempt because
  a permission prompt can legitimately wait for hours.
- `session-end` keeps a finished record for a short grace period so the ring does
  not flicker when a desktop agent closes its hook session every turn.
- A heartbeat (`control`) only refreshes `updated`; it never creates or revives a
  session.

Priority for the ring is `waiting > error > editing > tool > thinking > done > idle`.

## Rendering

`macos/AgentRingCore/Sources/AgentRingCore/FrameRenderer.swift` is pure: a
snapshot + config + `now` goes in, a 72-byte RGB array comes out.

- **Layout**: `split` divides the ring between the top N sessions, `focus` shows
  the most urgent one, `rotate` cycles one at a time.
- **Effects**: `pulse`, `breathe`, `solid`, `comet` (Orbit), `blink`, `flash`
  and `patches` (Raindrops). The comet uses a sub-LED Gaussian head and smoothstep
  tail so the peak slides between LEDs instead of snapping.
- **Colour**: one accent palette decides the running look — identity palettes
  (`state`, `source`), curated ramps spread around the ring, or the rainbow hue
  wheel. Waiting/done/error always keep their semantic state colour.
- **Power**: `currentLimitMa` scales the whole frame down when the estimated
  WS2812 current exceeds the budget.
- **Standby**: motion (`dot`, `orbit`, `breathe`) and colour (`mono` plus the
  shared curated ramps and `rainbow`) are separate axes. Orbit uses a fractional
  head and short tail; breathe overlaps consecutive breaths. Only mono exposes a
  colour well. The legacy `rainbow` mode migrates to `orbit` + the rainbow
  palette.
- **Night mode**: a local-time window multiplies the frame brightness down.
- **Effect preview**: `GET /preview?state=&effect=` renders one synthetic agent
  frame through the same pipeline. `POST /preview` installs that state/effect as
  a temporary override (TTL, refreshed by the app) that `/frame` and the 7802
  stream serve, so the physical ring mirrors the audition; `DELETE /preview`
  restores the live snapshot.

All output is 8-bit RGB. The firmware converts to GRB and hands the buffer to
the ESP32 RMT peripheral.

## Embedded service

`EmbeddedService.swift` is a Swift actor that owns:

- `RingStateStore` (event state), `RingConfig` (v3 settings) and persistence in
  `~/.agentring/` or `~/Library/Application Support/AgentRing/`.
- A minimal loopback HTTP/1.1 server (`HTTPServer.swift`, port 7801). It accepts
  one request per connection; the clients are the app, hooks and local adapters.
- A TCP frame server (`FrameStreamServer.swift`, port 7802) that advertises
  `_agentring._tcp` over Bonjour with the Mac's `host_id` in its TXT record, and
  pushes a frame every 33 ms to paired clients using each client's own geometry;
  unpaired rings are listed as candidates while a pairing window is open.
- Firmware updates (`FirmwareUpdater.swift`): manifest fetch and SHA-256
  verification, then a token-protected Wi-Fi OTA into the ring's inactive
  `min_spiffs` slot. Every build shares this path; a blank board or recovery
  uses the website's web flasher (ESP Web Tools, merged image).
- `/ingest`, `/state`, `/config`, `/capabilities`, `/sources`, `/preview`,
  `/frame`, `/health` and `/forget` endpoints. The firmware updater is an app
  concern, not an HTTP route.

The service starts in `AppDelegate.applicationDidFinishLaunching`; there is no
separate process to install, restart or supervise. The app's “Restart service”
button stops and restarts the in-process servers.

Security: HTTP is loopback-only; the TCP frame stream is LAN-visible so the ring
can connect, and paired clients are verified with their pairing secret (the v1
legacy path is not verified). There is no TLS; pairing only prevents mis-pairing
and cross-talk, not an active attacker. Use a trusted network. The service stores
no agent contents beyond the short session metadata shown on the Preview page.

## Ring pairing and multiple rings

Each ring derives a stable 8-character `ring_id` from `ESP.getEfuseMac()`; the Mac
generates and persists a `host_id` (UUID) on first launch. The Mac advertises
`id/name/v=2` in its `_agentring._tcp` TXT record, the ring advertises
`id/px/sh/fw/st`; TXT is discovery only and never carries trust.

- **Pairing**: an unpaired ring knocks on candidate Macs in the same subnet (hello
  v2 `state=unpaired`). An ordinary Mac replies `reject`; a Mac with an open
  pairing window replies `wait` and lists the ring under General → Ring. When the
  user picks it, the Mac sends `pair host/secret`; the ring saves NVS, blinks white
  three times and reconnects; the Mac writes `rings.json`.
- **Daily connection**: the ring only connects to the Mac whose TXT `id` equals its
  `pair_host`, sends hello v2 with its secret, and receives frames only after the
  Mac verifies it. `rings[]` in `/health` is the single source of truth for
  multiple rings.
- **Multiple rings and geometry**: one Mac can pair several rings; the 30 fps pump
  renders per client `(pixels, shape)` and distributes accordingly. Geometry lives
  in ring NVS and is edited through the ring's `POST /geometry`.
- **Compatibility**: v1 rings keep receiving frames but are never claimed; the app
  labels them “Legacy ring” and guides the OTA.
- **Reset**: “Forget” in the app prefers an online `POST /unpair`; offline it records
  `revoked` until the ring reconnects. The physical reset is three power cycles
  within ten seconds.

Protocol details (NVS keys, line format, state machine, timeouts, acceptance
matrix) are in [Ring pairing protocol](pairing.md); tradeoffs in
[ADR-011](decisions.md).

## Source detection

`SourceProbe` in `EmbeddedService.swift` is a small filesystem probe:

- DeepSeek Harness: `~/.dsh` and a profile plugin directory.
- Codex: `~/.codex/hooks.json` contains an AgentRing hook.
- Claude Code: `~/.claude/settings.json` contains an AgentRing hook.
- WorkBuddy: `~/.workbuddy/settings.json` (desktop app) or `~/.codebuddy/settings.json` (CodeBuddy IDE) contains an AgentRing hook.

It reads files only; it never installs or edits anything. `GET /sources` is
loopback-only because the payload contains local paths. Hook installation is a
repo command (`npm run install:codex` / `install:claude` / `install:workbuddy`)
while the in-app
installer is being ported to Swift for the sandboxed App Store build.

## DSH plugin

The plugin is a Host plugin; it runs in the DSH process and sends fire-and-forget
HTTP events to `127.0.0.1:7801`:

- `agent/created` → `session-start`
- `agent/status` → `thinking` while running, `turn-end` when idle
- `tools/pre-execute` / `tools/post-execute` → `tool-start` / `thinking`
- `approval/request` → `waiting`, then `thinking` after the decision
- `user-questions/request` → `waiting`, then `thinking` after the answer
- `agent/error` → `error`
- `agent/disposed` → `session-end`

Every 30 seconds it reconciles `ctx.agents.list()` with `/state` and sends a
heartbeat for known sessions. One keep-alive socket preserves event order and
avoids a TCP handshake per transition. Host plugins have no HMR: restart DSH or
toggle the bundle off/on after editing `index.js`.

## macOS app

`macos/Sources/AgentRing/` is a native SwiftUI menu-bar app:

- `AgentRingApp.swift` — `MenuBarExtra`, settings window, app delegate (starts
  the embedded service).
- `AgentRingModel.swift` — polls `/state` every 1.5 s, `/health` every 3 s,
  fetches `/capabilities` on connect, pushes config changes with a 350 ms debounce
  and computes active/waiting/error counts.
- `EmbeddedService.swift`, `HTTPServer.swift`, `FrameStreamServer.swift` — the
  in-process service described above.
- `AgentRingSession.swift` — ephemeral URLSession with no cache/cookies.
- `SettingsView.swift` — four-page sidebar shell (Preview, Lights, Sources,
  General). Preview keeps the ring hero on top and the live session list below;
  Lights keeps a live ring rail and splits its controls into display, standby,
  layout and states; Sources holds per-agent install/bridge status, the on-ring
  toggle and the colour well.
- `RingLayerView.swift` — preview renderer using `/frame` and 24 CALayers.
- `Theme.swift` — state labels/symbols/colours and the menu-bar icon.
- `MenuBarIcon.swift` — loads the build-generated template ring for the menu bar.

`ringConnected` is derived from `/health` stream counters, so “service is up”
and “the physical ring is receiving frames” are separate states.

## Firmware

`firmware/esp32/agentring_ring/` is an Arduino sketch for the ESP32-C3, split
into `leds`, `portal_ui` and `ring_client` modules:

- Loads Wi-Fi credentials from NVS; if none or a connection fails, starts a
  SoftAP + captive portal at `192.168.4.1`.
- Resolves `_agentring._tcp` with mDNS and chooses a **same-subnet IPv4** (the
  Mac may also expose bridge/Tailscale addresses).
- Connects once to the app's raw TCP frame stream on port 7802 and reads 72-byte
  frames continuously; there is no HTTP request per frame.
- Reconnects on a short read; an app restart or network drop cannot strand the
  ring.
- Converts RGB → GRB and drives the strip through the ESP-IDF RMT peripheral.
- Falls back to a dim offline pattern when Wi-Fi or the service is unavailable.

See [Architecture decisions](decisions.md) for the polling, firmware HTTP and OTA tradeoffs.
