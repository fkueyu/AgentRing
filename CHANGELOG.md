# Changelog

All notable changes are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project uses
[semantic versioning](https://semver.org/).

## [Unreleased]

## [0.10.5] - 2027-01-01

### Added

- The macOS app now has an explicit firmware update section with separate
  **Check for updates** and **Update firmware** actions. It shows the ring and
  site versions, the update status, and only enables flashing after a check has
  found a newer version for that ring. Per-ring menus can target a specific ring
  before checking.
- Wi-Fi OTA now reports real byte-level progress across download, SHA-256
  verification, flashing and reboot, and verifies that the ring's `GET /version`
  matches the published version before reporting success. OTA rejections and
  dropped connections are reported as errors instead of being swallowed.

### Changed

- Version bump so rings running 0.10.4 are offered the rebuilt image over
  Wi-Fi OTA. Firmware behavior is unchanged from 0.10.4.

## [0.10.4] - 2027-01-01

### Fixed

- The WorkBuddy hook installer now writes both `~/.workbuddy/settings.json`
  (used by the WorkBuddy desktop app) and `~/.codebuddy/settings.json` (CodeBuddy
  IDE). Previously it only wrote the latter, so hooks never fired in the desktop
  app. Uninstall now targets only the `--source workbuddy` entries.

### Changed

- Version bump so rings running 0.10.3 are offered the rebuilt image over
  Wi-Fi OTA. Firmware behavior is unchanged from 0.10.3.

## [0.10.3] - 2027-01-01

### Changed

- Version bump so rings already running the 0.10.2 stability firmware are
  offered the rebuilt image over Wi-Fi OTA. Two different images were published
  as 0.10.2 — the earlier one predates the reconnection and link-loss fixes —
  and the app only offers OTA when the site version is strictly newer than the
  ring's version. Firmware behavior is unchanged from the final 0.10.2 image.

## [0.10.2] - 2027-01-01

### Added

- WorkBuddy (CodeBuddy) is now a first-class source alongside Codex and Claude
  Code. `npm run install:workbuddy` merges the shared AgentRing hook shim into
  `~/.codebuddy/settings.json` (backing up first, preserving other hooks), and
  `GET /sources` detects both the `~/.codebuddy` install and the bridge. Its
  events use the existing Claude-compatible payload and appear as the orange
  `WorkBuddy` source.

### Fixed

- The ring no longer mistakes frames it is receiving for a lost app link. The main
  loop checked frame freshness with a timestamp taken before `ringPoll()`, which
  blocks until the next 30 fps frame is due (and also runs mDNS queries and
  pairing handshakes). The unsigned age then wrapped around, so a freshly drawn
  frame counted as stale and the amber “link lost” comet painted over it for
  30 s — the ring looked amber right after pairing even though frames were
  flowing. The loop now re-reads the clock after polling. Right after pairing it
  stays dark for a 5 s grace period while it reconnects to the Mac it just paired
  with, and a paired ring that has not received a frame since boot shows the
  cyan connecting dots instead of the amber link-loss animation.
- The menu-bar item is a native `NSStatusItem` again. SwiftUI's `MenuBarExtra`
  padded its label on both sides, so the ring sat in a 48 pt slot next to 24 pt
  system icons and menu-bar managers such as Thaw drew it as an oversized
  placeholder. The ring and its session count are now one template image and the
  item is sized to the artwork, so it matches the other icons and reads the same
  everywhere.
- Two rings from the same batch no longer overwrite each other in the app. The
  firmware derived `ring_id` from the low 32 bits of the MAC, which only cover
  the OUI and the first serial byte, so consecutive chips got the same id and
  pairing the second ring replaced the first record. Firmware now builds the
  id from the last 4 MAC bytes.
- A ring that comes back with a new id keeps its record: the app looks the
  secret up across all rings and moves the entry to the new id, preserving the
  name and paired date. Paired hellos whose secret the Mac does not know are
  answered with `revoke`, so a ring with an outdated pairing clears itself
  instead of retrying forever.
- A ring that drops off Wi-Fi for a few seconds no longer waits out an mDNS
  lookup and a flat 5 s retry before it draws again: after the first successful
  connection it probes the Mac's cached address first and reconnects with the
  paired hello, falling back to mDNS only when that address no longer answers.
  Retries back off 1 s → 2 s → 4 s → 5 s instead of always waiting 5 s, and a
  silent Wi-Fi stall is detected after 6 s instead of 10 s.
- A short Wi-Fi outage no longer flips the ring into its pairing portal. The
  firmware waits two minutes of continuous failure before opening the AP (was
  45 s) and retries the saved network every 15 s while the portal is up (was
  60 s), so a router reboot does not cost a minute of recovery.
- The app closes a ring's previous connection when that ring reconnects. A stale
  keepalive socket could keep the ring listed as connected and absorb frames
  meant for the new connection.

### Changed

- The menu-bar app now writes its log to `~/Library/Logs/AgentRing.log`.
  launchd discarded stdout/stderr, so connect/disconnect events and their
  timestamps were impossible to inspect after a drop.
- `StatusItemController.swift` is now listed in the Xcode project as well as the
  Swift package. The native menu-bar rewrite added the file to SPM only, so the
  App Store Xcode target failed to compile with `cannot find type
  'StatusItemController' in scope`.

## [0.10.0] - 2026-11-30

### Added

- Ring pairing and multiple rings per Mac. Every ring gets a stable id derived
  from its MAC and a unique mDNS name; the app persists a host id and advertises
  it in the `_agentring._tcp` TXT record. Unpaired rings knock, the app's
  **General → Ring** pairing window lists candidates, and the chosen Mac hands
  out a secret the ring stores in NVS; afterwards the ring only connects to that
  Mac, so several Macs and rings on one LAN no longer cross-talk. The app lists
  rings with identify/rename/geometry/OTA/forget, reports per-ring health and
  streams frames per client geometry. Firmware 0.10.0 adds the pairing state
  machine, `GET /pair`, `POST /identify` and `POST /unpair`; v1 rings keep working
  unpaired. Protocol: `docs/pairing.md` (ADR-011).
- `scripts/pairing_e2e.py` exercises the whole pairing handshake against a fake
  ring (CI-friendly, no hardware needed).

### Fixed

- The frame stream now uses TCP keepalive, drops a client when a send fails and
  only counts a client after its geometry hello. A ring that loses Wi-Fi can no
  longer leave a half-open socket that makes the app report “connected” while
  the ring shows its amber link-loss animation.

### Removed

- The in-app USB serial flasher, its `ESPSerialFlasher`/`ESPFlashProtocol` code and
  the `DIRECT_BUILD` split. The local build and the App Store build now share one
  code path; blank-board and recovery flashing live in the website's web flasher
  (ESP Web Tools, merged image), and the app only updates over Wi-Fi OTA.

## [0.9.2] - 2026-11-28

### Added

- Change the LED geometry from the app: **General → LEDs → Edit**
  opens a small editor for the ring/strip shape and the pixel count (1–300),
  writes it to the controller over Wi-Fi and reads the result back. The
  controller exposes `GET /geometry` and a token-protected
  `POST /geometry?pixels=N&shape=ring|strip` for scripts, persists the change in
  NVS and reconnects its frame stream so the app picks up the new hello.

## [0.9.1] - 2026-11-28

### Added

- LED geometry end to end. The firmware keeps the pixel count (1–300) and the
  ring/strip shape in NVS, asks for both in the provisioning portal, exposes a
  serial `geometry` command, and announces the result on connect
  (`AGENTRING hello 1 pixels=N shape=ring|strip`). The app renders and previews
  the same count and topology: strip comets bounce instead of wrapping, the
  layout schematic and power estimate follow the count, and **General →
  Hardware** shows what the ring reported.
- The website's web flasher publishes the firmware through ESP Web Tools from
  the same manifest the app's OTA uses.

### Fixed

- Ring OTA uploads no longer fail with `UPDATE_ERROR_DECRYPT` when the HTTP
  headers and the first image bytes arrive in one TCP segment. The OTA server
  reads exactly through the header terminator before consuming the image body,
  so `Update.write` always receives the image from its first byte.
- The app reads the ring's `/version` before offering an OTA, shows the ring's
  version and blocks downgrades when the site manifest is older. `waitForOTA`
  now uses an 8 s timeout; the ring's HTTP server is serviced between frame
  writes and can take a few seconds to answer.
- `scripts/build-firmware.mjs` refuses to publish when
  `AGENTRING_FW_VERSION` in `config.h` differs from the root `VERSION`, so the
  manifest and the ring's `/version` cannot drift apart again.

## [0.9.0] - 2026-11-25

A self-contained App Store build with OTA firmware updates and a native demo.

### Added

- `AgentRingCore`, a Swift 6 port of the service state model. The first slices
  are the per-session state machine (done hold, stale fallback, session-end
  grace, out-of-order guards, persistence), the v3 `RingConfig` with the
  service's ranges/defaults/colour fallbacks, and the 72-byte frame renderer
  (layout, accent palettes, per-state effects, standby, gamma/night and power).
- Hardware photos of the assembled 24-LED ring and the PCB dimensions under
  `hardware/photos/`, linked from both hardware guides and used on the website.
- `scripts/build-firmware.mjs` builds the USB app/merged images and publishes a
  SHA-256 manifest under the website's `/agentring/firmware/` path.
- An Xcode App Store target (`macos/AgentRing.xcodeproj`) with App Sandbox,
  network/USB entitlements, Hardened Runtime, a privacy manifest, an asset
  catalog and the AppIcon. The self-contained service and USB firmware flasher
  now run in-process/natively; sandboxed source setup, signing and TestFlight are
  still pending, so do not submit it yet.
- **Demo mode** in **General → Maintenance** replaces the live sessions with
  three synthetic agents for demos and App Store review; the frame pump, menu
  bar and ring continue normally.
- Native USB firmware flashing for the direct/recovery build: **General → Ring
  firmware** fetches the official manifest, verifies the app image SHA-256,
  configures the ESP32-C3 ROM loader's SPI flash, writes 1 KB blocks at
  `0x10000` and hard-resets the ring. Verified on a connected ESP32-C3.
- Ring startup/connection feedback: two fast boot laps, a two-dot Wi-Fi search
  animation, and an amber breathing link-loss indication that turns all LEDs off
  after 30 seconds while the ring keeps reconnecting in the background.
- Wi-Fi OTA for App Store builds: firmware switched to `min_spiffs` dual 1.5 MB
  app partitions, a token-protected LAN HTTP endpoint streams the image into the
  inactive partition, and the App verifies SHA-256 before upload. Verified
  end-to-end on the ring; Wi-Fi/NVS are preserved.
- The app now hosts the HTTP API (7801), TCP frame stream (7802), Bonjour
  advertisement, config/state persistence and source detection itself. The
  code and runtime no longer depend on a Node daemon or launchd job.

### Changed

- Removed the external Node daemon, its launchd installer, `daemon.log` and the
  browser preview. The app starts and supervises its embedded service; the
  Sources page now detects hooks but does not run installers from the sandbox.
- The macOS app, `AgentRingCore` and the Xcode App Store target now use the
  Swift 6 language mode.
- Documentation is now bilingual: the root README, every guide under `docs/`,
  the component READMEs, the enclosure print/assembly notes, `CONTRIBUTING`,
  `SECURITY` and `CODE_OF_CONDUCT` have Chinese and English versions. The
  official site is linked from the README and the repository homepage.

## [0.4.0] - 2026-11-25

A bilingual interface and a more comfortable sidebar header.

### Added

- The app interface can switch between Simplified Chinese and English in
  **通用 → 语言**, or follow the system language. The choice applies immediately
  and is saved per user; it does not affect the service or the ring protocol.

### Fixed

- The sidebar logo and title now use the same wider inset as the navigation
  icons, instead of sitting against the window edge.

## [0.3.0] - 2026-11-25

One palette model, a Sources page that detects and installs agent bridges, and
effect previews that mirror to the physical ring.

### Added

- The Sources page is its own sidebar section (⌘3): it detects whether
  DeepSeek Harness / Codex / Claude Code are installed, and whether AgentRing is
  connected (a DSH profile plugin, a Codex / Claude hooks file). Missing hooks
  can be installed with one click: the service runs AgentRing's own installer
  (`scripts/install-codex-hooks.mjs`, new
  `scripts/install-claude-hooks.mjs`), which merges into the tool's config,
  keeps existing hooks and writes a timestamped backup. The Claude installer
  includes `StopFailure`, so failed turns reach the red error state. The command is still
  shown for manual use, and DSH's package-manager command stays copy-only. New
  agents are added by registering one probe and, optionally, one installer in
  `macos/Sources/AgentRing/EmbeddedService.swift`.
- The state table previews the selected state/effect in the left ring rail and
  on the physical ring through the service's preview override. Each effect option
  carries a one-line hint, and the done/stale timing controls use steppers
  instead of tick-marked sliders.
- Dev-only screenshot hooks: `AGENTRING_WINDOW_HEIGHT` fits a long page into one
  capture, and `AGENTRING_BASE` points the app at a lab service so the live ring
  is untouched.

### Changed

- Effect previews in 灯光 → 状态 now mirror to the physical ring. The service
  holds a temporary preview override (`POST /preview`) that `/frame` and the TCP
  stream serve; the app refreshes its 45 s TTL every 15 s while auditioning and
  `DELETE`s it when the preview closes, the section changes or the window goes
  away. The ring rail also reads `/frame`, so the screen and the hardware cannot
  disagree; a preview that outlives its client expires and returns to live.
- Source toggles and colours moved off 灯光 → 状态 to the new 来源 page, and the
  lighting page is colour + motion only. 通用 moves to ⌘4, so the sidebar is now
  four pages (⌘1 预览, ⌘2 灯光, ⌘3 来源, ⌘4 通用).
- Colour is now one vocabulary instead of four. `display.accent` picks what a
  running session is coloured by — 状态色 / 来源色 / the curated 霓虹、日落、薄荷、
  极光、暖光 ramps / 彩虹 — and the idle ring picks from the same catalogue
  (单色 + the same ramps and rainbow). Waiting, done and error always keep their
  reminder colour, whatever the accent is. Selecting a palette is a value change
  and never rewrites other fields.
- The Lights page is down to four sections: 显示 / 待机 / 布局 / 状态. Colour and
  motion now share the 状态 section — one accent picker, then one row per state
  with its effect and speed, then the source list and timing — so the two are no
  longer edited on separate pages. The colour wells shown are only the ones the
  renderer actually reads: six state wells for 状态色, three reminder wells for a
  ramp, and per-source wells only under 来源色. The old 主题, 色彩模式 and
  单色用色 controls are gone.
- The rail's overview card follows the selection: accent swatches plus the three
  reminder states, and the layout schematic now uses the accent palette instead
  of always drawing the six state colours.
- Standby no longer conflates motion with colour: 单点转圈 and 彩虹转圈 drew the
  identical comet, so they are merged into one 巡游 mode. Standby colour lives in
  the shared palette catalogue (单色 / 霓虹 / 日落 / 薄荷 / 极光 / 暖光 / 彩虹),
  and the colour well only appears for 单色. Legacy `standby: "rainbow"` configs
  migrate to 巡游 + 彩虹 and keep their look.
- Layout uses equal-width segmented pickers for 最多分段 (1–8) and 分段间隔
  (0–3) instead of sliders; rotate/hold/stale duration sliders snap to whole
  seconds or minutes. Fractional legacy values are normalized to integers.
- Motion presets are now per-state: 彗星 is renamed 巡游, 随机读写 is renamed
  雨滴, and 常亮 is offered only for done/error. Thinking moves from 脉冲 to
  呼吸; tool offers 呼吸/巡游/脉冲; editing offers 雨滴/脉冲; waiting keeps
  呼吸/闪烁. Effects removed from a state migrate to its new default.
- 雨滴 (`patches`) now follows WLED's 1D Rain instead of random breathing
  patches: drops spawn at random offsets, drift clockwise with short fading
  trails, and each split segment gets its own phase.
- Motion speed is now per-state (`motion.speeds.<state>`): every row in the
  state table has its own 0.2–3.0× control, and standby speed is independent of
  motion speed. The old global `motion.tempo` is removed; a v1 config seeds the
  per-state values from it once.
- The macOS settings window is now a 920×680 sidebar app with a calm neutral
  palette, a vector brand mark, live macos/AgentRingCore/ring status in the sidebar and a
  hidden title bar that keeps the chrome seamless in light and dark mode.
  Keyboard shortcuts (⌘1–⌘4) switch pages.
- The Lights page is a lighting studio instead of a ten-section scrolling form:
  a persistent live ring rail with a section-specific overview, full-width
  sliders, palette tiles and a state table instead of a wall of pickers.
- Preview is a two-column hero with a state-tinted aura around the ring; Sessions
  and General share the same card layout, page headers and alignment.
- The separate Sessions page was folded into Preview: the ring hero moved up and
  the lower half now holds the live session list, so Sessions no longer needs a
  sidebar entry of its own.
- The ESP32 config portal now runs on 2.4 GHz channel 6 instead of the default
  channel 1. The setup AP sits inches from the ring, so sharing channel 1 with
  the router could mask the router's 2.4 GHz BSSID and jam the ring's own
  station association attempts. The portal log now prints its channel.

### Removed

- Configuration v3 drops `display.theme`, `display.colorMode`,
  `display.gradientTo`, `display.solidColorBy` and `motion.tempo`. v2 configs
  are migrated on load by following the result that was actually visible
  (rainbow → rainbow; a gradient built from a curated theme → that ramp;
  otherwise the state/source palette that was in use). The file is rewritten in
  place once on the next service start.

### Fixed

- Custom source colours never reached the LEDs. `renderFrame` passed a single
  hex string to `colorFor`, which expects a `{source: hex}` map, so every source
  silently fell back to its brand colour. Configured hexes now win, with the
  brand colour only as the fallback.
- Selecting 薄荷 or 霓虹 while 单色 / 按状态 was active changed nothing visible:
  the theme only rewrote source colours and the colour mode, neither of which
  the renderer read in that combination. The v3 accent palette makes every
  selection immediately visible.
- The DSH bridge now reports `waiting` for approvals and `ask_user_question`.
  `approval/request` and `user-questions/request` are waterfall events, and the
  desktop forwarding answerer was registered before the plugin, so the bridge's
  observer never ran. It now registers with `prepend` and delegates with
  `next()`, keeping the client as the actual answerer.

## [0.2.0] - 2026-11-24

### Added

- Runtime Wi-Fi provisioning: an `AgentRing-XXXX` SoftAP, captive portal at
  `http://192.168.4.1/`, and serial commands (`wifi`, `wifi portal`,
  `wifi status`, `wifi clear`, `info`, `reboot`).
- Ring-liveness status in the app (`/health` LAN frame counters) and an fps
  readout in the preview.
- Preview attention chips for waiting approvals and errors; menu-bar hand/alert
  indicators and project-first session labels.
- Destructive-action confirmations for clearing sessions and restoring defaults.
- Sub-LED comet head, deeper pulse/breathe troughs, and a 30 fps frame loop.
- Comet background is much darker so the rotating head stands out.
- File editing uses a new `patches` effect: a quiet 0.05/0.04 ambient floor
  with two or three adjacent LEDs breathing at random offsets on large
  segments, and one or two on small segments.
- The preview, `/state`, `/config` and all mutations are loopback-only; only
  `/frame` and `/health` are reachable from the LAN.
- Config reset is service-owned (`POST /config/reset`), so the app no longer
  overwrites the full source palette with its offline fallback.
- Effect IDs, labels and defaults now come from `macos/AgentRingCore/Sources/AgentRingCore/RingConfig.swift`; the
  app fetches them through `GET /capabilities` instead of duplicating pickers
  and labels in Swift.
- Added HTTP integration tests for local/LAN route access, `/config/reset`,
  `/capabilities`, malformed JSON and oversized bodies.
- CI now compiles the ESP32 firmware with the documented FQBN and cached core.
- Split the 700-line SettingsView into per-tab files plus shared controls.
- Split the ESP32 sketch into `leds`, `portal_ui` and `ring_client` modules;
  `agentring_ring.ino` now only owns setup/loop, provisioning and serial commands.
- Added a single `VERSION` source; `npm run version:sync` updates package
  versions and the app build reads it for `Info.plist`.
- Recorded transport and firmware decisions (polling, blocking /frame, local-only
  control plane) in `docs/decisions.md`.
- Added configurable standby modes: a single static dot, a single-colour orbit,
  a rainbow orbit, or a randomly positioned breathing dot; selectable in the app.
- Random breathing crossfades: the next LED starts while the previous breath is
  nearly out, and `standbySpeed` controls orbit and breath speed.
- Standby dot/orbit colours are configurable; orbit/rainbow use a fractional
  head and a short tail so rotation no longer looks like discrete jumps.
- `/health` reports `lanLastFrameFrom`; the app shows the ring IP in General.
- Replaced per-frame HTTP polling with a persistent raw TCP frame stream on
  port 7802; firmware reads 72-byte frames continuously and reconnects on a
  short read. The App still uses `/frame` for its preview.
- Paced firmware display to 33 ms, drops stale buffered frames, tolerates 2 s
  stream stalls, and excludes localhost test clients from ring liveness.
- App icon generated from the brand ring in `macos/Resources/Logo.png`.
- Menu bar item uses a template silhouette of the brand ring, generated at build time.
- Settings uses one page tint across all tabs; Sessions is a grouped form like
  Lights/General. The preview uses a narrow circular track, with the LEDs on
  its centreline and their glow spilling over both edges.

### Changed

- Repository reorganized into `macos/AgentRingCore/`, `macos/`, `packages/dsh-plugin/`,
  `firmware/esp32/`, `scripts/` and `docs/`; the macOS app now builds with SPM.
- Settings tab renamed from “设置” to “灯光”; unused sources collapse into a
  disclosure group; gamma/stale controls have explanatory captions.
- `/state` no longer carries the full config; the app fetches `/config` on
  connect, and `/health` is polled for ring liveness.
- Mutating service endpoints are loopback-only and CORS wildcards were removed.

### Fixed

- `/frame` now sends `Content-Length`; the firmware also accepts chunked
  responses, so the ring actually receives 72-byte frames.
- mDNS resolution picks a same-subnet IPv4 instead of `0.0.0.0` or a Tailscale
  address on multi-interface Macs.
- A failed `/frame` request drops the stale keep-alive client, so the ring
  recovers after a service restart.
- Stale sessions now degrade after `staleMinutes`; `waiting` is exempt.
- An errored turn stays red until the next turn instead of turning green.
- Split layouts distribute leftover LEDs evenly (5 agents: 4/4/4/4/3).
- Full-config posts from the app apply a newly selected theme.
- Normal app quit no longer gets relaunched by launchd.

## [0.1.0] - 2026-11-23

Initial local prototype: state service, 24-LED renderer, preview page, Codex hooks,
DSH Host plugin, native SwiftUI menu-bar app and ESP32-C3 firmware.
