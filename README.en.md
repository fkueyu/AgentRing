<p align="center"><img src="macos/Resources/Logo.png" width="112" alt="AgentRing logo"></p>

# AgentRing

[中文](README.md) · [English](README.en.md) · [Website](https://ainx.ink/agentring/)

Turn the live state of the AI agents on your Mac into a visual signal on a ring
of 24 WS2812B LEDs.

AgentRing is a local-first macOS app with the state machine, renderer and local
service built in. It collects Codex / DeepSeek Harness / Claude Code activity,
renders a 72-byte RGB frame and serves it to its own preview and to the ESP32-C3
ring. There is no external Node daemon and no launchd helper.

Current version **0.4.0** · [Website](https://ainx.ink/agentring/) · [Installation](docs/installation.md) · [Usage](docs/usage.md) · [Changelog](CHANGELOG.md)

![Preview](docs/images/settings-preview.png)

The screenshot shows the Chinese interface; switch the app to English in
**General → Language**.

## Features

- **Status at a glance**: waiting for approval, error, editing, running a tool, waiting for the model, done and idle each get their own colour and effect; standby and running share one palette family (mono / neon / sunset / mint / aurora / ember / rainbow), while waiting, done and error always keep their reminder colours.
- **One frame, one truth**: the Swift `FrameRenderer` in `macos/AgentRingCore/` is the only renderer. The app preview reads `/frame` and the ESP32 reads the persistent TCP frame stream on 7802, so both consume the same bytes.
- **Self-contained service**: the app hosts the HTTP API (`127.0.0.1:7801`), the TCP stream (`0.0.0.0:7802`), config/state persistence and Bonjour discovery in-process. The runtime no longer needs Node or launchd.
- **Native macOS app**: a SwiftUI menu-bar utility; the settings window has four pages — Preview, Lighting, Sources and General — with the live session list in the lower half of Preview.
- **Bilingual**: **General → Language** switches the interface between 中文 and English and follows the system by default.
- **Demo mode**: **General → Maintenance** can replace the live sessions with three synthetic agents, so the preview, menu bar and ring motion can be demonstrated without any agent or hardware.
- **Firmware update**: **General → Ring firmware** checks the official manifest, downloads the app image and verifies its SHA-256. App Store builds update over Wi-Fi (OTA, inactive `min_spiffs` partition); the direct/recovery build can also flash over native USB-Serial/JTAG. Wi-Fi/NVS are preserved.
- **Preview matches the ring**: when you audition an effect under **Lighting → States**, the ring shows the same composed frame; leaving the preview restores the live state right away.
- **The Sources page checks its own bridge**: it detects DeepSeek Harness / Codex / Claude Code and reads whether the DSH plugin and the Codex / Claude hooks are installed. Hook installation is currently a repo command (`npm run install:codex` / `install:claude`); other tools can report events to `/ingest`.
- **DSH host plugin**: lifecycle, tool calls, approvals and `ask_user_question` are all reported.
- **Wireless provisioning**: without Wi-Fi the board starts an `AgentRing-XXXX` hotspot; open `192.168.4.1` on a phone to provision; settings are stored in NVS.
- **Reproducible setup**: Swift 6 tests for the state/config/renderer core, plugin tests, an SPM/Xcode build and Arduino CLI firmware builds.

## Structure

```text
AgentRing/
├── macos/
│   ├── AgentRingCore/      Swift 6 state machine, config, frame renderer + tests
│   ├── Sources/AgentRing/  SwiftUI app + embedded HTTP/TCP service
│   └── build.sh
├── packages/dsh-plugin/    DeepSeek Harness host plugin
├── firmware/esp32/         ESP32-C3 + 24×WS2812B
├── hardware/               3D-printed enclosure and real photos
├── scripts/                hook shim and optional Codex / Claude hook installers
├── docs/                   Installation, usage, architecture, configuration, hardware, development, decisions
└── tools/                  Terminal preview, PNG rendering
```

```text
DSH ──plugin───────┐
                   ├─→ AgentRing.app (127.0.0.1:7801) ─→ TCP stream 7802 (72B @30fps) ─→ ESP32-C3 ─→ 24×WS2812B
Codex ──hooks──────┘          │
                              └─→ in-app preview / frame
```

## Quick start

### Requirements

macOS 14+, Xcode 27 / Swift 6, the Xcode command line tools; the app icon needs
Python 3 + Pillow (`python3 -m pip install pillow`); firmware flashing needs
Arduino IDE 2.x + esp32 core 3.x. The parts list is in
[Hardware](docs/hardware.md).

Node.js 22+ is **not** needed to run AgentRing. It is only used by the DSH plugin
tests and the optional Codex / Claude hook installers.

### 1. Build and install the app

```sh
git clone <repo-url> AgentRing
cd AgentRing
swift test --package-path macos/AgentRingCore
./macos/build.sh
cp -R dist/AgentRing.app /Applications/
open /Applications/AgentRing.app
```

The app starts its embedded service automatically and advertises
`_agentring._tcp`. A menu-bar item appears with no Dock icon. If the icon is
hidden by Thaw / Bartender / Ice or by macOS “System Settings → Menu Bar”, allow
AgentRing to show there first.

### 2. Verify the local service and ring

```sh
curl -s http://127.0.0.1:7801/health | python3 -m json.tool
# sessions, frames, streamClients, streamFrames
```

The ring finds the Mac over Bonjour and connects to TCP `7802`; a healthy result
has `streamClients: 1` and a growing `streamFrames`. The app's **General** page
shows the same state.

### 3. Install the DSH plugin

```sh
dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"
```

Restart DSH after changing plugin code, or toggle the bundle off and on in
Plugins. The Sources page detects whether DSH itself and the plugin are
installed.

### 4. Connect Codex / Claude Code

Install the hooks from the repo:

```sh
npm run install:codex     # Codex only
npm run install:claude    # Claude Code only
```

The installers merge into `~/.codex/hooks.json` / `~/.claude/settings.json`,
keep existing hooks, back up the files and are idempotent. The Sources page
detects the result; one-click installation from inside the app is still on the
App Store work list.

### 5. Compile and flash the firmware

```sh
CLI="/Applications/Arduino IDE.app/Contents/Resources/app/lib/backend/resources/arduino-cli"
FQBN="esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs"
"$CLI" compile --fqbn "$FQBN" firmware/esp32/agentring_ring
"$CLI" upload  -p /dev/cu.usbmodemXXXX --fqbn "$FQBN" firmware/esp32/agentring_ring
```

On first boot the board starts an `AgentRing-XXXX` hotspot; connect from a
phone and open `http://192.168.4.1/` to provision, or type `wifi` on the serial
console at 115200. The ring finds the Mac on the same subnet over
`_agentring._tcp`; set a static `AGENTRING_HOST` in `config.h` if needed.

### 6. Acceptance checks

- at least one “Wired” on the Sources page;
- a running session appears on the Preview page;
- clicking an effect under Lighting → States makes the ring show the same frame;
- `curl /health` reports `streamClients` 1 and a growing `streamFrames`.

See [Installation](docs/installation.md) for the full install, upgrade,
uninstall and troubleshooting flow; see [Usage](docs/usage.md) for the
interface and day-to-day operation.

## Documentation

| Document | What it covers |
|---|---|
| [Installation](docs/installation.md) | Requirements, app/embedded service/firmware, connecting agents, upgrade and uninstall, troubleshooting |
| [Usage](docs/usage.md) | The four pages, states and palettes, previews, sources, shortcuts, FAQ |
| [Architecture](docs/architecture.md) | Data flow, state machine, rendering, plugin, app and embedded service |
| [Configuration and API](docs/configuration.md) | Config keys, palettes/effects, source detection, HTTP endpoints |
| [Hardware](docs/hardware.md) | Wiring, power, provisioning, flashing, troubleshooting |
| [Development](docs/development.md) | Directory conventions, tests, builds, plugin hot reload, release checklist |

## Status and limitations

- Current version 0.4.0; config is v3. The external Node daemon was removed in this development line; the app hosts the service itself.
- The primary integration today is DeepSeek Harness; the Codex / Claude Code hooks can be installed from the repo, but are not installed by default. Claude Code's `StopFailure` also drives the error state.
- The local service has no authentication: HTTP binds loopback only; the read-only TCP frame stream on `7802` is open to the LAN. Use it on trusted networks only.
- One-click hook installation and the App Store distribution path (USB flasher, sandbox file access, TestFlight) are still in progress.
- The firmware provisioning hotspot is open by default; set `AP_PASSWORD` in `config.h`.
- The app is ad-hoc signed; distribution needs Developer ID + notarization.
- Brightness and colour of the glowing ring follow the physical LEDs; the app preview adds halo and opacity polish on top.

## Development

```sh
npm test                              # DSH plugin test
swift test --package-path macos/AgentRingCore   # 29 core tests
swift build -c release --package-path macos
./macos/build.sh
npm run version:check                 # VERSION matches package.json files
```

Read [CONTRIBUTING.md](CONTRIBUTING.md) before submitting. Security issues:
[SECURITY.md](SECURITY.md). Community expectations:
[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## License

MIT, see [LICENSE](LICENSE).
