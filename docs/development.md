# Development

[中文](development.zh.md) · [English](development.md)

## Prerequisites

- macOS 14+ and Xcode 27 / Swift 6.
- Xcode command line tools (`swift`, `swiftc`, `iconutil`, `sips`).
- Python 3 + Pillow for `macos/make-icon.py`.
- Arduino IDE 2.x + esp32 core 3.x for firmware work.
- Node.js 22+ only for the developer scripts: the DSH plugin tests, the Codex /
  Claude / WorkBuddy hook installers, `install:app`, `version:sync` /
  `version:check`, `build:firmware` and `tools/ring-ascii.mjs`. The AgentRing
  runtime has no Node dependency.
- DeepSeek Harness CLI for plugin development (`dsh`).

## Setup

```sh
git clone <repo-url> AgentRing
cd AgentRing
swift test --package-path macos/AgentRingCore
./macos/build.sh
open dist/AgentRing.app
```

The app is a Swift Package under `macos/`; `macos/AgentRingCore/` is a local
Swift package used by both SPM and the Xcode project.

## Localization

The app ships Simplified Chinese and English. Static copy lives in
`macos/Resources/{en,zh-Hans}.lproj/Localizable.strings`, keyed by the Chinese
source string; `build.sh` copies both `.lproj` folders into the app bundle.
Strings assembled at runtime (counts, statuses, effect labels) go through `L10n`
in `Sources/AgentRing/Localization.swift`. When adding copy, update both
`.strings` files and run the app with `AGENTRING_LANGUAGE=en` to check the
English layout.

## Tests

```sh
npm test                                        # DSH plugin
swift test --package-path macos/AgentRingCore   # 60 tests
```

The Swift suite covers the per-session state machine (done hold, stale fallback,
session-end grace, out-of-order guards, persistence), the v3 config
defaults/ranges/fallbacks, the frame renderer (layout, semantic and source
colours, standby, power budget, night mode), device geometry, the demo
director, the firmware manifest/version helpers and the pairing core
(line parser, hello parser, pairing store, secret/rekey/revoke). Add a
regression test before fixing a bug in `AgentRingCore`.

Build the app:

```sh
swift build -c release --package-path macos
./macos/build.sh
xcodebuild -project macos/AgentRing.xcodeproj -scheme AgentRing \
  -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

`build.sh` compiles the SPM executable, packages `Info.plist`, generates the icon
and ad-hoc signs `dist/AgentRing.app`.

## Core development

`macos/AgentRingCore/Sources/AgentRingCore/`:

- `RingStateStore.swift` — event vocabulary, state machine, TTLs, persistence.
- `RingConfig.swift` — v3 schema, defaults, ranges, fallbacks.
- `FrameRenderer.swift` — pure renderer: layout, accent palettes, effects,
  gamma, power budget, standby and night mode.
- `RingModels.swift` — events, snapshots, wire/persistence types, hook mapper.
- `RingTypes.swift` — shared geometry/enums used by models and the renderer.
- `DeviceGeometry.swift` — pixel count + ring/strip validation and defaults.
- `PairingLine.swift`, `PairingStore.swift`, `StreamHello.swift` — pairing
  line format, `rings.json`/`identity.json` persistence and hello parsing.
- `FirmwareManifest.swift`, `FirmwareVersion.swift` — OTA manifest model and
  version comparison.
- `DemoDirector.swift` — the three synthetic sessions behind Demo mode.

The embedded service and app live in `macos/Sources/AgentRing/`:

- `EmbeddedService.swift` — HTTP 7801, TCP 7802, preview, persistence, sources.
- `HTTPServer.swift` — loopback HTTP/1.1 server.
- `FrameStreamServer.swift` — TCP frame stream, hello/pairing state machine and
  Bonjour advertisement.
- `FirmwareUpdater.swift` — manifest fetch, SHA-256 verification and Wi-Fi OTA.
- `AgentRingApp.swift` — settings `Window`, app delegate
  (`StatusItemController.swift` owns the `NSStatusItem` and its menu).
- `AgentRingModel.swift` — `/state` (1.5 s), `/health` (3 s, 1.5 s while
  pairing), `/sources` (10 s), config debounce.
- `RingLayerView.swift` — one CALayer per LED driven by `/frame` at 30 fps.
- `SettingsView.swift`, `PreviewTab.swift`, `LightingTab.swift`,
  `LightingPanels.swift`, `SourcesTab.swift`, `GeneralTab.swift` — the
  four-page interface plus its panels.
- `RingManagementSheets.swift`, `GeometryEditor.swift`,
  `ControllerSetupView.swift` — pairing, rename, geometry and setup sheets.
- `DesignSystem.swift`, `SettingsControls.swift`, `Theme.swift`,
  `MenuBarIcon.swift`, `Localization.swift` — shared UI pieces, state styling,
  menu-bar image composition and runtime strings.

For screenshots, launch with `AGENTRING_TAB=preview` (or `options`, `sources`,
`general`; `options` is the Lighting page), `AGENTRING_LANGUAGE=en` and,
optionally, `AGENTRING_WINDOW_HEIGHT=1150`, `AGENTRING_OPEN_SETTINGS=1`,
`AGENTRING_APPEARANCE=light|dark`. On the Lighting page,
`AGENTRING_LIGHTING_SECTION=display|standby|layout|states` picks a section and
`AGENTRING_MOTION_PREVIEW=thinking:breathe` starts an effect preview.
`AGENTRING_BASE=http://127.0.0.1:7803` points the UI at a lab service;
`AGENTRING_DATA_DIR`, `AGENTRING_HTTP_PORT` / `AGENTRING_STREAM_PORT`,
`AGENTRING_GEOMETRY` and `AGENTRING_FIRMWARE_BASE` override the service side.

The app is a menu-bar utility (`LSUIElement`), so it has no Dock icon. If the
menu-bar icon is hidden, allow AgentRing in macOS “Menu Bar” settings and in any
menu-bar manager (Thaw, Bartender, Ice).

## DSH plugin development

```sh
dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"
```

The profile stores a symlink to this checkout. After editing `index.js`, restart
DSH or toggle the bundle off/on in Plugins. The plugin talks only to
`127.0.0.1:7801`; no credentials are involved.

## Firmware development

See [Hardware](hardware.md) for wiring and flashing. Compile before committing:

```sh
arduino-cli compile --fqbn "esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs" \
  firmware/esp32/agentring_ring
```

Do not commit `.bin` artifacts. If the serial command set or NVS keys change,
update `docs/hardware.md` and `CHANGELOG.md`.

## Pairing protocol and end-to-end tests

The pairing contract is [Ring pairing protocol](pairing.md); change that document
first, then both the firmware and the app.

- Pure parsing/storage lives in `macos/AgentRingCore/Sources/AgentRingCore/`
  (`StreamHello.swift`, `PairingLine.swift`, `PairingStore.swift`).
- Unit tests are in `macos/AgentRingCore/Tests/AgentRingCoreTests/PairingCoreTests.swift`.
- End to end without hardware: `scripts/pairing_e2e.py` starts a fake ring and
  runs “window closed → reject, window open → knock → candidate pairing → frames
  → reconnect → revoke → legacy frames”.

```sh
swift test --package-path macos/AgentRingCore
swift build --package-path macos
python3 scripts/pairing_e2e.py          # ports 1801/1802 by default
AGENTRING_E2E_HTTP_PORT=1811 AGENTRING_E2E_STREAM_PORT=1812 python3 scripts/pairing_e2e.py
```

`--keep-data` keeps the temporary data directory, `--verbose` prints detailed
logs.

## Style and commits

- Two-space JavaScript, four-space Swift, two-space C++.
- Keep pure logic in `AgentRingCore/` so it can be tested without HTTP or timers.
- Use `fix(area): …` / `feat(area): …` commit subjects; explain *why* in the body.
- CI runs `npm run version:check`, the DSH plugin test, the Swift core tests, a
  Swift/Xcode app build (asserting the binary contains no USB serial code) and an
  ESP32 firmware compile; run the same locally before opening a PR.
- Do not commit Wi-Fi credentials, tokens or signing material.

## Documentation

- `README.md` (Chinese) and `README.en.md` (English) are the public entry points:
  website, App Store download, supported hardware and usage. Keep both in sync;
  build and contributor details belong in this directory, not on the README.
- `docs/installation.md` / `docs/installation.zh.md` own deployment, upgrade,
  uninstall and setup troubleshooting; `docs/usage.md` / `docs/usage.zh.md` own
  the interface and daily behaviour.
- Every explanatory document has an English and Chinese version; update both in
  the same change. `CHANGELOG.md` remains the English release log.
- `docs/configuration.md` / `docs/configuration.zh.md` and the relevant ADR must
  change with any config field, route or rendering rule.
- Screenshots live in `docs/images/`. Rebuild the app first so the version in the
  sidebar is current. The checked-in images are from 0.4.0 and the App Store
  shots in `macos/AppStore/screenshots/` from 0.9.2, so both predate the current
  General and Sources pages; recapture them when the interface changes.

## Release checklist

1. Set `VERSION`, move `CHANGELOG.md` `[Unreleased]` into a dated `[x.y.z]`
   section, update the supported-version table in `SECURITY.md`, then
   `npm run version:sync`.
2. `npm test`, `swift test --package-path macos/AgentRingCore` and
   `npm run version:check`.
3. `swift build -c release --package-path macos && ./macos/build.sh`, install the
   app and confirm the sidebar/About show the new app and service version
   (`/health.version`).
4. Firmware compile; flash and verify `/health` `streamFrames ≈ 30/s`.
5. Refresh the screenshots and any doc that mentions the version or the UI.
6. Tag the source for history; publish firmware through the website's flasher
   manifest (see `scripts/build-firmware.mjs`). Do not attach app builds to a
   GitHub release — the app ships through the Mac App Store and the repository
   hosts source code and documentation only.
