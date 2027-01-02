# Contributing to AgentRing

[中文](CONTRIBUTING.zh.md) · [English](CONTRIBUTING.md)

Thanks for taking the time to improve AgentRing. The runtime is now a
self-contained macOS app plus a DSH plugin and firmware; keep changes scoped so
the app, core and firmware stay easy to review and test.

## Repository layout

| Path | What it is |
|---|---|
| `macos/AgentRingCore/` | Swift 6 state machine, config, frame renderer, pairing helpers and tests |
| `macos/Sources/AgentRing/` | SwiftUI app + embedded HTTP/TCP service |
| `macos/AppStore/` | App Store screenshots and metadata |
| `packages/dsh-plugin/` | DeepSeek Harness Host plugin |
| `firmware/esp32/agentring_ring/` | ESP32-C3 Arduino sketch |
| `hardware/` | Photos and the printable V5 enclosure |
| `scripts/` | Hook shim, Codex/Claude/WorkBuddy hook installers, version/build/install scripts and the pairing e2e test |
| `docs/` | Installation, usage, pairing, architecture, configuration, hardware, development and decisions |
| `tools/` | Small local utilities (ASCII ring preview, PNG renderer) |

## Requirements

- macOS 14 or newer for the app and service.
- Xcode 27 / Swift 6 and the Xcode command line tools.
- Python 3 + Pillow (`python3 -m pip install pillow`) for the app icon pipeline.
- Arduino IDE 2.x with **esp32 by Espressif 3.x** for firmware work.
- Node.js 22+ only for the developer scripts (DSH plugin tests, hook installers,
  `install:app`, `version:*`, `build:firmware`, `tools/ring-ascii.mjs`); the
  AgentRing runtime has no Node dependency.
- DeepSeek Harness CLI (`dsh`) only when developing the DSH plugin.

## Setup

```sh
git clone <repo-url> AgentRing
cd AgentRing
swift test --package-path macos/AgentRingCore
npm test                        # DSH plugin
./macos/build.sh                # build dist/AgentRing.app
```

The app starts the embedded service on launch; there is no separate daemon to
install. `npm run install:app` is an optional LaunchAgent for the
direct-download build and is not needed for normal development.

## Code style

- **Swift**: four-space indent, `///` documentation for non-obvious public
  behavior, `// MARK:` sections in long files. Keep the app native: no web view,
  no third-party UI dependency.
- **JavaScript**: ES modules, two-space indent, keep the existing style within a
  file. The DSH plugin is dependency-free.
- **Firmware**: two-space indent, comments explaining hardware behavior rather
  than restating the code. Keep the sketch dependency-free beyond the official
  esp32 core.
- **Markdown**: wrap prose at a reasonable width; use relative links.
- Never commit Wi-Fi credentials, API keys, tokens or signing material. Wi-Fi is
  provisioned at runtime and stored in NVS.

## Tests

- Core: `swift test --package-path macos/AgentRingCore` (state machine, config,
  renderer, geometry, pairing core). Add a regression test for every
  state/config/render fix.
- Plugin: `npm test`; version consistency: `npm run version:check`.
- App: `swift build -c release --package-path macos`, `./macos/build.sh` and a
  manual pass through **Preview / Lighting / Sources / General**.
- Firmware: `arduino-cli compile --fqbn "esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs" firmware/esp32/agentring_ring`
  and, when hardware is available, a flash + serial check. CI uses ESP32 core
  3.3.12.
- Service smoke test: launch the app, then
  `curl -s http://127.0.0.1:7801/health` and
  `curl -s http://127.0.0.1:7801/state`.

## DSH plugin changes

```sh
dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"
```

Host plugins are loaded in-process. After editing `index.js`, restart DSH or
toggle the bundle off/on in Plugins. Verify with:

```sh
curl -s http://127.0.0.1:7801/state
```

## Hook installer changes

Codex, Claude Code and WorkBuddy share `scripts/agentring-hook.sh`; the
installers copy it to `~/.agentring/hook.sh` and merge only their own hook
entries (`~/.codex/hooks.json`, `~/.claude/settings.json`,
`~/.workbuddy/settings.json` + `~/.codebuddy/settings.json`). Test with
`--dry-run` first, then confirm the tool's next session appears on the ring.
The embedded service does **not** run installers from the app; do not add a
filesystem write path for those tool configs to the sandboxed service.

## App and core changes

- Keep pure logic in `macos/AgentRingCore/`; the app target should only own HTTP
  transport, UI and persistence.
- When adding a config field, update `RingConfig` defaults/ranges, the Swift
  tests, `/capabilities` if needed, and both `docs/configuration` files.
- When adding an effect or palette, update `RingConfig` (allowed sets and
  defaults), `FrameRenderer`, the Swift tests and `Capabilities.fallback` in
  `AgentRingModel.swift` (the catalogue `/capabilities` serves).
- Run `swift test` and the Xcode unsigned build before opening a PR:

```sh
xcodebuild -project macos/AgentRing.xcodeproj -scheme AgentRing \
  -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

## Commits

Use an imperative subject such as `fix(core): keep error state until the next
turn` or `feat(service): add TCP frame stream`. Explain *why* in the body. Keep
unrelated refactors in separate commits.

## Release

1. Set `VERSION`, move CHANGELOG `[Unreleased]` into a dated section, update
   `SECURITY.md`, then `npm run version:sync`.
2. `npm test`, `swift test --package-path macos/AgentRingCore`,
   `npm run version:check`.
3. `swift build -c release --package-path macos && ./macos/build.sh`; install and
   verify the app and service versions.
4. Firmware compile; flash and verify `/health` `streamFrames ≈ 30/s`.
5. Refresh screenshots and tag the release.
