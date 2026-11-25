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
| Content rights | AgentRing is original software; Codex, Claude, DeepSeek Harness and other product names are trademarks of their owners and are used only to describe integrations. |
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

It turns the live activity of Codex, DeepSeek Harness and Claude Code into a 24-LED ring and a menu-bar app that stays out of the way. Waiting, error, editing, running-tool, thinking, done and idle each get a distinct colour and motion, so you can glance at the ring instead of switching windows.

FEATURES

• Live status ring — see which agent needs attention at a glance.
• One frame, one truth — the app preview and the physical ring receive the same 72-byte frame.
• Lighting studio — brightness, gamma, power protection, night mode, standby, layout and per-state effects, with a live preview.
• Demo mode — explore the full interface with three synthetic sessions when no agent or ring is available.
• Local-first — no account, no cloud, no analytics, no advertising.
• Firmware updates — compatible ESP32-C3 rings update over Wi-Fi with a verified image.
• Bilingual — switch between English and Simplified Chinese at any time.

HARDWARE

AgentRing is designed for an open-source ESP32-C3 board driving a 24 × WS2812B ring. The hardware is optional for trying Demo mode, and is not sold inside the app. Agent integrations and the physical ring are set up outside the App Store sandbox; the app links to the setup guide.

PRIVACY

Session metadata stays on your Mac. The local HTTP API binds to loopback; only the read-only frame stream is exposed on the local network for the ring. There is no account, no cloud sync, no analytics and no advertising.

Requires macOS 14 or later. AgentRing is a menu-bar utility with no Dock icon.

## Keywords

AI agent,status light,menu bar,LED ring,ESP32,developer tools,Codex,Claude,DeepSeek,firmware

## What’s New in 0.9.0

AgentRing 0.9.0 introduces the self-contained local service, Demo mode and verified Wi-Fi firmware updates for the ESP32-C3 ring, with a refreshed bilingual interface.

## Review Notes

AgentRing is a menu-bar companion for an optional open-source ESP32-C3 LED ring. There is no account, login, purchase or cloud account.

To review the complete interface without hardware:
1. Open AgentRing from the menu bar, then Settings (⌘,).
2. Go to General → Maintenance.
3. Enable Demo mode. Preview shows three synthetic sessions; Lighting shows the live ring preview and the menu bar updates.

The app starts a local-only service on 127.0.0.1:7801/7802 and advertises _agentring._tcp for the ring. All HTTP routes are loopback-only; the read-only TCP frame stream is local-network only.

The App Store build updates compatible ring firmware over Wi-Fi (OTA) only. It does not access USB. The direct-download/recovery build also supports USB flashing, but that build is not submitted.

Agent integrations (Codex, DeepSeek Harness, Claude Code) are installed by the user outside the App Store sandbox. The Sources page links to the setup guide and never writes those tools’ configuration files. No user data is collected.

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
