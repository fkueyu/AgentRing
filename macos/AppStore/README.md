# App Store assets

This folder contains the Mac App Store screenshots and localized metadata for
AgentRing. Screenshots are 2560 × 1600 PNGs; each language has three pages:
Preview, Lighting and General. They were captured from the app with Demo mode enabled
(the App Store target renders the same interface). Sources is not shown because the sandboxed build only links
to the external agent setup guide.

The full copy/paste listing, including category, age rating, privacy, export
compliance and review contact, is in
[`listing/en-US/listing.md`](listing/en-US/listing.md). The text files below are
the same copy in App Store Connect's per-field format.

Metadata files use App Store Connect's field names:

- `name.txt`, `subtitle.txt`, `promotional_text.txt`
- `description.txt`, `keywords.txt`
- `support_url.txt`, `marketing_url.txt`, `privacy_url.txt`
- `release_notes.txt`, `review_notes.txt`

App version: **0.10.0**.

Before uploading:

1. Sign in to App Store Connect and create the macOS app record for
   `ink.ainx.AgentRing` under team `UKK3BUGG85`.
2. Set category **Developer Tools** (secondary: Utilities), age rating 4+.
3. Upload the three screenshots for each localization.
4. Paste the matching metadata files.
5. In Xcode, select the AgentRing scheme, **Any Mac**, then **Product → Archive**.
6. In Organizer, choose **Distribute App → App Store Connect → Upload**.
   Xcode uploads directly; no manual `.pkg` is required. The app record must
   already exist in App Store Connect with the same bundle ID.
7. Submit with the review notes, especially the Demo mode steps.

The App Store target has App Sandbox, Hardened Runtime, network client/server
and no USB entitlement. Firmware updates use OTA in every build; blank boards
and recovery use the web flasher at <https://ainx.ink/agentring/flash/>. The
direct-download build (`./macos/build.sh`) is feature-identical.

`com.apple.security.network.server` is deliberate: the app listens on TCP 7802
because the ring connects to it (Bonjour `_agentring._tcp`), and on
127.0.0.1:7801 for the embedded API its own UI and the CLI hooks use. App Review
flagged this entitlement as unused during the 0.9.0 submission; the reply and
the verification steps are in
[`app-review-entitlement-reply.md`](app-review-entitlement-reply.md), and the
same justification is the first section of `metadata/*/review_notes.txt`.
Do not delete the entitlement to clear the warning — the ring and the hooks stop
working.
