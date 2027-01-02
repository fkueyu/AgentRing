# AgentRing — App Store Connect (English, U.S.)

## App Information

| Field | Value |
|---|---|
| Name | AgentRing: AI Status Ring |
| Subtitle | Menu-bar control for AI agents |
| Bundle ID | ink.ainx.AgentRing |
| SKU | agentring-macos-001 |
| Primary language | English (U.S.) |
| Category | Developer Tools |
| Secondary category | Utilities |
| Content rights | AgentRing is original software; Codex, Claude, DeepSeek Harness, WorkBuddy and other product names are trademarks of their owners and are used only to describe integrations. |
| Age rating | 4+ |
| Price | Free |
| Copyright | 2026 AINX |
| Support URL | https://ainx.ink/agentring/support/ |
| Marketing URL | https://ainx.ink/agentring/ |
| Privacy URL | https://ainx.ink/agentring/privacy/ |

App Store names are unique as a complete string. If **AgentRing: AI Status Ring** is also taken, use **AgentHalo: AI Status Ring** as the fallback and keep the bundle ID, subtitle and screenshots unchanged.

## Promotional Text

A quiet, native status light for the AI agents running on your Mac.

## Description

AgentRing is a quiet, native status light for the AI agents running on your Mac.

It turns the live activity of Codex, Claude Code, DeepSeek Harness and WorkBuddy into a WS2812B LED ring (24 LEDs by default, 1–300 configurable) and a menu-bar app that stays out of the way. Waiting, error, editing, running-tool, thinking, done and idle each get a distinct colour and motion, so you can glance at the ring instead of switching windows.

FEATURES

• Live status ring — see which agent needs attention at a glance.
• One frame, one truth — the app preview and the physical ring receive the same frame, 3 bytes per LED (72 bytes on the default 24-LED ring).
• Lighting studio — brightness, gamma, power protection, night mode, standby, layout and per-state effects, with a live preview.
• Demo mode — explore the full interface with three synthetic sessions when no agent or ring is available.
• Local-first — no account, no cloud, no analytics, no advertising.
• Firmware updates — compatible ESP32-C3 rings check for a newer image and update over Wi-Fi with SHA-256 verification and byte-level progress.
• Bilingual — switch between English and Simplified Chinese at any time.

HARDWARE

AgentRing is designed for an open-source ESP32-C3 board driving a WS2812B ring or strip (24 LEDs by default, 1–300 configurable). The hardware is optional for trying Demo mode, and is not sold inside the app. Agent integrations and the physical ring are set up outside the App Store sandbox; the app links to the setup guide.

PRIVACY

Session metadata stays on your Mac. The local HTTP API binds to loopback; only the read-only frame stream is exposed on the local network for the ring. There is no account, no cloud sync, no analytics and no advertising.

Requires macOS 14 or later. AgentRing is a menu-bar utility with no Dock icon.

## Keywords

AI agent,status light,menu bar,LED ring,ESP32,developer tools,Codex,Claude,DeepSeek,firmware

## What’s New in 0.10.5

AgentRing 0.10.5 adds a dedicated Firmware update section to the General page: check the official site against the ring’s firmware, then update over Wi-Fi with byte-level progress across download, SHA-256 verification, flashing and reboot; the update is marked complete only after the ring reports the expected version. WorkBuddy is now a first-class source alongside Codex, Claude Code and DeepSeek Harness, the menu-bar item is a native icon that matches the other menu-bar items again, and the app writes its log to ~/Library/Logs/AgentRing.log. Pairing and reconnection are sturdier too: rings from the same hardware batch no longer collide, a ring that reconnects with a new id keeps its name, unknown pairings clear themselves, and a ring tries the Mac’s cached address first with 1 s → 2 s → 4 s → 5 s backoff and waits two minutes before falling back to its setup portal. Rings on firmware 0.10.0 or later pair; older firmware still streams without pairing.

## Review Notes

AgentRing is a menu-bar companion for an optional open-source ESP32-C3 LED ring. There is no account, login, purchase or cloud account.

To review the complete interface without hardware:
1. Open AgentRing from the menu bar, then Settings (⌘,).
2. Go to General → Preferences.
3. Enable Demo mode. Preview shows three synthetic sessions; Lighting shows the live ring preview and the menu bar updates.

App Sandbox entitlements: com.apple.security.network.server is required and actively used.
• Inbound TCP 7802 from the ring. The ESP32-C3 ring is the hardware this app drives. After pairing on the same Wi-Fi it finds the Mac through Bonjour (_agentring._tcp) and opens a TCP connection to the app, then keeps reading the RGB frame the app renders — 72 bytes on the default 24-LED ring, 3 bytes per LED up to 300 (≈30 fps). The frame path is inbound only — the app does not dial the ring for frames — so only the server entitlement makes it possible; without it the ring receives no frames. (The app→ring connections are the optional firmware upload, geometry edit, identify and forget on the ring's HTTP port 8080; all are outbound and use network.client.)
• Inbound HTTP on 127.0.0.1:7801. The embedded service is queried by the app's own UI (GET /state, /health and /frame drive the preview, menu bar and diagnostics), and by user-installed CLI hooks and local adapters that POST /ingest to report agent activity. The listener binds to 127.0.0.1 explicitly and rejects any non-loopback request.
The submitted Info.plist declares NSLocalNetworkUsageDescription and NSBonjourServices (_agentring._tcp) for exactly this connection.

No content is served to the internet. The only LAN-facing listener is the read-only frame stream: it writes frames, accepts no commands and serves no files. Outbound traffic (firmware manifest and image from https://ainx.ink) uses com.apple.security.network.client, which is also present.

Verify in the submitted build:
1. Open AgentRing, press ⌘, → General. The header shows “Service running” for the built-in service on 127.0.0.1:7801.
2. In Terminal: curl http://127.0.0.1:7801/health
3. lsof -nP -iTCP:7801 -sTCP:LISTEN (binds 127.0.0.1 only) and lsof -nP -iTCP:7802 -sTCP:LISTEN (the ring stream)
4. dns-sd -B _agentring._tcp shows the Bonjour service the ring uses to find the app.

If the entitlement is removed, both listeners fail to bind, General shows “Service offline”, and neither the physical ring nor the hook integrations work. There is no separate server feature that could be dropped.

The app contains no serial-port or USB flashing code and declares no USB entitlement. Firmware updates are Wi-Fi OTA only; a blank board or recovery is handled by the web flasher on https://ainx.ink/agentring/flash/.

Agent integrations (Codex, Claude Code, DeepSeek Harness, WorkBuddy) are installed by the user outside the App Store sandbox. The Sources page links to the setup guide and never writes those tools’ configuration files. No user data is collected.

## App Privacy

- Data collected: **None**
- Tracking: **No**
- Third-party advertising: **No**
- Analytics: **No**
- Account required: **No**

## Export Compliance

The app uses only standard Apple OS/HTTPS networking and SHA-256 integrity checks. It does not implement custom cryptography. Confirm the export-compliance answer against your own distribution situation.

## Review Contact

- Name: `<YOUR_NAME>`
- Email: `<YOUR_EMAIL>`
- Phone: `<YOUR_PHONE>`

## Screenshots

Upload these three files from `macos/AppStore/screenshots/en-US/`:

1. `01-preview.png`
2. `02-lighting.png`
3. `04-general.png`
