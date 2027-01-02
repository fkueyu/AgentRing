<p align="center"><img src="macos/Resources/Logo.png" width="112" alt="AgentRing"></p>

# AgentRing

[中文](README.md) · [English](README.en.md) · [Website](https://ainx.ink/agentring/)

Turn your AI agents' live status into a desk light: a macOS menu-bar app plus an
ESP32-C3 ring or strip.

[Website](https://ainx.ink/agentring/) · [Web flasher](https://ainx.ink/agentring/flash/) · [Install](docs/installation.md) · [Usage](docs/usage.md)

> **GitHub hosts the source code and documentation only — no compiled builds.**
> Install the app from the Mac App Store; flash the firmware with the web
> flasher, then update it over Wi-Fi from the app.

![Preview](docs/images/settings-preview.png)

## Download the app

- **Mac App Store**: coming soon; this line will link to the listing once it is live.
- Requires macOS 14 or later.
- No hardware needed to explore the interface: **General → Preferences → Demo mode**
  replaces live sessions with synthetic ones.
- Before the App Store listing is live, developers can build from source (see
  [Development](docs/development.md)).

<!-- App Store: replace “coming soon” with the https://apps.apple.com/... link when live. -->

## Supported hardware

| Item | Requirement |
|---|---|
| Controller | ESP32-C3, 4 MB flash, native USB (driver-free USB-C data cable) |
| LEDs | WS2812B ring or strip, 1–300 pixels; 24-LED ring by default |
| Wiring | DIN → **GPIO10**; LEDs on their own 5 V supply, common ground; 330 Ω series resistor, 3.3 → 5 V level shifter recommended |
| Power | ~60 mA per LED at full white: ~1.44 A for 24, ~3.6 A for 60 |
| Enclosure | V5 3D-printed case: [hardware/enclosure/v5](hardware/enclosure/v5/) |
| Firmware | 0.10.0+ (required for pairing; currently 0.10.5; older firmware still streams unpaired); first flash with the web flasher, then Wi-Fi OTA from the app |

You do not need a pre-flashed controller: any ESP32-C3 board with native USB
plus a WS2812B ring or strip works. The light and the Mac must share a 2.4 GHz
network.

## Using it

1. **Flash the firmware**: open the [web flasher](https://ainx.ink/agentring/flash/)
   in Chrome or Edge, connect the controller over USB-C and install. Blank boards
   only.
2. **Provision**: after it reboots, join the `AgentRing-<ring_id>` hotspot, open
   `http://192.168.4.1/`, pick a 2.4 GHz network and confirm the LED shape
   (ring/strip) and pixel count.
3. **Install the app**: get AgentRing from the Mac App Store and open it. The
   menu-bar icon appears and the light is discovered. Pair once under
   **General → Ring → Pair a ring…** (several Macs and rings each pair with their
   own counterpart).
4. **Connect agents**: the **Sources** page only reports what it detects. Bridge
   files live outside the app sandbox, so install them from the repo: the
   DeepSeek Harness plugin with
   `dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"`, and the Codex /
   Claude Code / WorkBuddy hooks with `npm run install:codex` / `install:claude` /
   `install:workbuddy`. The app never edits their config.
5. **Tune the light**: **Lighting** controls brightness, palette, effects and
   standby; **Preview** shows exactly the frame the hardware receives.
6. **Update firmware**: **General → Ring → Firmware update**, then **Check for
   updates** followed by **Update firmware** (with download and flash progress).
   It writes the inactive partition and keeps Wi-Fi and geometry settings.

Full steps: [Installation](docs/installation.md) · [Usage](docs/usage.md) · [Pairing](docs/pairing.md).

## Hardware and enclosure

- Wiring, power, provisioning and troubleshooting: [Hardware](docs/hardware.md)
- V5 enclosure (STLs, Blender source, print/assembly notes):
  [hardware/enclosure/v5](hardware/enclosure/v5/)
- V5 is the only enclosure version kept in the repository.

## Source and development

This repository only carries source code and documentation — no app or firmware
builds. Layout:

```text
macos/AgentRingCore/      Swift state machine, config, geometry and frame renderer
macos/Sources/AgentRing/  SwiftUI app with the embedded HTTP/TCP service
macos/AppStore/           App Store screenshots and metadata
packages/dsh-plugin/      DeepSeek Harness plugin
firmware/esp32/           ESP32-C3 firmware
hardware/enclosure/v5/    V5 3D-printed enclosure
scripts/                  Hook shim, hook installers and build/release scripts
tools/                    Local debugging tools (ASCII ring, PNG renderer)
docs/                     Installation, usage, pairing, architecture, config, decisions, hardware, development
```

Build and test (Xcode 27 / Swift 6):

```sh
swift test --package-path macos/AgentRingCore
./macos/build.sh
```

See [Development](docs/development.md) for the full guide, and read
[CONTRIBUTING.md](CONTRIBUTING.md) before sending changes.

## Links

- Website: <https://ainx.ink/agentring/>
- Web flasher: <https://ainx.ink/agentring/flash/>
- Support: <https://ainx.ink/agentring/support/>
- Privacy: <https://ainx.ink/agentring/privacy/>
- Changelog: [CHANGELOG.md](CHANGELOG.md)
- License: MIT, see [LICENSE](LICENSE)
