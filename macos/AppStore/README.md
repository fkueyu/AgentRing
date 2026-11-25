# App Store assets

This folder contains the Mac App Store screenshots and localized metadata for
AgentRing. Screenshots are 2560 × 1600 PNGs; each language has three pages:
Preview, Lighting and General. They were captured from the App Store build with
Demo mode enabled. Sources is not shown because the sandboxed build only links
to the external agent setup guide.

Metadata files use App Store Connect's field names:

- `name.txt`, `subtitle.txt`, `promotional_text.txt`
- `description.txt`, `keywords.txt`
- `support_url.txt`, `marketing_url.txt`, `privacy_url.txt`
- `release_notes.txt`, `review_notes.txt`

Before uploading:

1. Sign in to App Store Connect and create the macOS app record for
   `com.agentring.app` under team `UKK3BUGG85`.
2. Set category **Developer Tools** (secondary: Utilities), age rating 4+.
3. Upload the three screenshots for each localization.
4. Paste the matching metadata files.
5. Build a distribution archive:
   `xcodebuild -project macos/AgentRing.xcodeproj -scheme AgentRing -configuration Release -archivePath /tmp/AgentRing.xcarchive archive`
   and export/upload with an App Store distribution certificate.
6. Submit with the review notes, especially the Demo mode steps.

The App Store target has App Sandbox, Hardened Runtime, network client/server
and no USB entitlement. Firmware updates use OTA. The direct-download build
(`./macos/build.sh`) keeps the USB flasher for recovery.
