# AgentRing for macOS

[中文](README.zh.md) · [English](README.md)

A native SwiftUI menu-bar app with the local service embedded. No agent
internals are read directly, and the preview uses the same `/frame` bytes as the
ESP32. There is no external daemon; `npm run install:app` is an optional
LaunchAgent installer for the direct-download build only.

```sh
./macos/build.sh
cp -R dist/AgentRing.app /Applications/
open /Applications/AgentRing.app
```

Requires macOS 14+, Xcode 27 / Swift 6, and Python 3 + Pillow for the icon
pipeline. The app and `AgentRingCore` use the Swift 6 language mode. The app version comes from the root `VERSION` file at build
time; the sidebar and the **General** footer show the app and service versions separately. The app is built with
Swift Package Manager (`Package.swift`) and packaged/ad-hoc signed by
`build.sh`.

## Xcode / App Store

`project.yml` is the source of truth for the Xcode App Store target; the
generated `AgentRing.xcodeproj` is committed so Xcode and CI do not need
XcodeGen. Regenerate it after editing the spec, and after adding or removing
files under `Sources/AgentRing/` or `Resources/` — the project lists files
explicitly, so a stale `.xcodeproj` will not see them:

```sh
cd macos
xcodegen generate
xcodebuild -project AgentRing.xcodeproj -scheme AgentRing \
  -configuration Release CODE_SIGNING_ALLOWED=NO build
```

The target adds App Sandbox + Hardened Runtime, network client/server
entitlements, the app icon asset catalog, the privacy manifest and both
localizations. The server entitlement is required: the ring connects inbound on
TCP 7802 and the embedded API listens on 127.0.0.1:7801. Rationale and the App
Review reply are in
[`AppStore/app-review-entitlement-reply.md`](AppStore/app-review-entitlement-reply.md).
`build.sh` produces the local development build (same feature set as the App
Store target, without the sandbox), and `AgentRingCore` is Swift 6 language
mode; run its tests with
`swift test --package-path macos/AgentRingCore`. The app has no USB flasher:
blank boards and recovery use the web flasher at
<https://ainx.ink/agentring/flash/>, and the app only updates over Wi-Fi OTA.
CI asserts the binary contains no serial code.

**Not submission-ready yet:** signing, TestFlight and the App Store submission
are still pending. The self-contained service is embedded in the app, so the
runtime no longer uses Node or launchd, every build updates firmware over Wi-Fi
OTA, and the review notes and entitlement reply in
[`AppStore/`](AppStore/README.md) are written. In-app hook installation is not
implemented: the Sources page is probe-only in every build (no install command,
no one-click button) and `POST /sources/<id>/install` returns 501.

| File | Responsibility |
|---|---|
| `Sources/AgentRing/AgentRingApp.swift` | Settings `Window`, app delegate; hands off to the status item |
| `Sources/AgentRing/StatusItemController.swift` | Native `NSStatusItem`, its menu (Settings, notices, sessions, Restart service, Quit) and tooltip |
| `Sources/AgentRing/MenuBarIcon.swift` | Composes the template ring with the active count and attention glyphs |
| `Sources/AgentRing/AgentRingModel.swift` | `/state` (1.5 s), `/health` (3 s), `/sources` (10 s), config push |
| `Sources/AgentRing/SettingsView.swift` | Sidebar shell, navigation and window behaviour |
| `Sources/AgentRing/PreviewTab.swift` | Live ring preview, legend and the integrated session list |
| `Sources/AgentRing/LightingTab.swift` | Lighting studio shell: live rail, section bar and overview cards |
| `Sources/AgentRing/LightingPanels.swift` | Display / standby / layout / states panels; accent palette + per-state effect/speed; previews are mirrored through `POST /preview` |
| `Sources/AgentRing/SourcesTab.swift` | Install/connection status per agent (via `/sources`), on-ring toggles and colour wells |
| `Sources/AgentRing/GeneralTab.swift` | Ring list, pairing, OTA firmware update, preferences, version footer |
| `Sources/AgentRing/FirmwareUpdater.swift` | Manifest fetch, SHA-256 verification and Wi-Fi OTA |
| `Sources/AgentRing/RingManagementSheets.swift`, `GeometryEditor.swift`, `ControllerSetupView.swift` | Pairing/rename/forget sheets, LED geometry editor and the setup guide |
| `AgentRingCore/` | Swift 6 core: state machine, v3 config, frame renderer, geometry, pairing core, firmware helpers with 60 tests |
| `Sources/AgentRing/EmbeddedService.swift` | In-process HTTP 7801/TCP 7802, preview, pairing, persistence and source probe |
| `Sources/AgentRing/HTTPServer.swift` | Loopback HTTP/1.1 server |
| `Sources/AgentRing/FrameStreamServer.swift` | TCP frame stream, hello/pairing state machine and `_agentring._tcp` Bonjour advertisement |
| `Sources/AgentRing/SettingsControls.swift` | Session rows, badges and attention chips |
| `Sources/AgentRing/DesignSystem.swift` | Cards, headers, sliders, choice tiles and the ring stage |
| `Sources/AgentRing/RingLayerView.swift` | One CALayer per LED driven by `/frame` at 30 fps (previews are service state) |
| `Sources/AgentRing/AgentRingSession.swift` | Ephemeral URLSession; no CFNetwork sleep assertions |
| `Sources/AgentRing/Theme.swift` | State labels, SF Symbols, state colours and source labels |
| `Sources/AgentRing/Localization.swift` | Language switch, localized service labels and runtime strings |
| `Resources/en.lproj`, `Resources/zh-Hans.lproj` | Interface strings; `build.sh` copies both into the app bundle |
| `Resources/Logo.png` | Brand logo used to generate the app and menu-bar icons |
| `Resources/MenuBarIcon.png`, `@2x` | Generated template menu-bar icons |
| `make-icon.py` | Crops/masks the logo into the 1024 px app icon used by `build.sh` |
| `project.yml` | XcodeGen spec for the App Store target |
| `AgentRing.xcodeproj` | Generated Xcode project (App Store packaging) |
| `Configuration/` | Info.plist, App Sandbox entitlements and privacy manifest |
| `Assets.xcassets` | AppIcon asset catalog |

The app is `LSUIElement`: no Dock icon. If no menu-bar icon appears, allow
AgentRing in macOS “Menu Bar” settings and in Thaw/Bartender/Ice.

The interface follows the system language by default and can be switched in
**General → Preferences**. Static copy is keyed by the Chinese source string in the two
`.lproj` files; runtime copy (counts, service labels, statuses) goes through
`L10n`. New visible strings need both the Chinese key and the English value.
