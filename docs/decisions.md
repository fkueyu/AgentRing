# Architecture decisions

[中文](decisions.zh.md) · [English](decisions.md)

Small, local tool: prefer the simplest design that keeps the ring responsive and
the API surface boring. These notes record the decisions that would otherwise be
re-litigated.

## ADR-001: Keep HTTP polling between the service and the menu-bar app

**Status:** accepted, 2026-11-24.

The app needs a menu-bar count even when the preview window is closed. Today it
polls `/state` every 1.5 s, `/health` every 3 s (1.5 s while a pairing window is
open) and `/sources` every 10 s; the preview fetches `/frame` at 30 fps only
while visible.

| Option | Tradeoff |
|---|---|
| Polling (current) | Stateless, easy to recover, no long-lived server state; up to 1.5 s state latency |
| Server-Sent Events | Lower latency and fewer requests; needs reconnect/backoff, event IDs and an app-side long-lived task |
| WebSocket | Bidirectional overkill for a one-way status feed |

**Decision:** keep polling for now. The state transitions that matter (waiting,
error) are also visible on the physical ring, and 1.5 s is well below the time a
person needs to notice a menu-bar change. Revisit if latency becomes a stated
requirement, if the app runs on a battery-sensitive machine, or if several
clients make polling measurable.

## ADR-003: The service is the only renderer and the only effect catalogue

**Status:** accepted, 2026-11-24.

`FrameRenderer.render` is the single visual contract: the app preview reads it
over `/frame` and the ESP32 reads the same `pixels × 3` bytes over the TCP
stream. The allowed effect sets and their defaults live in
`macos/AgentRingCore/Sources/AgentRingCore/RingConfig.swift`; the option labels,
blurbs, swatches and standby defaults live in `Capabilities.fallback` in
`macos/Sources/AgentRing/AgentRingModel.swift`, which the service serves at
`GET /capabilities`. The app decodes that response instead of maintaining a
second picker/label table.

**Tradeoff:** the app keeps `Capabilities.fallback` itself as an offline
fallback so settings still render when the service is down; adding an effect
means updating both `RingConfig` and that fallback. The renderer switch still
needs a code branch per effect, but config validation and UI options come from
one catalogue.

## ADR-004: The control plane is loopback-only

**Status:** accepted, 2026-11-24.

All HTTP routes on 7801 — including `/state`, `/config`, `/config/reset`,
`/sources`, `/frame`, `/health`, `/preview` and every mutation — bind
`127.0.0.1` and reject non-loopback requests with 403. Only the read-only TCP
frame stream on 7802 is reachable from the LAN, because that is the one thing
the ESP32 needs. `/state` contains cwd paths, so exposing it to the LAN was both
a privacy and an unnecessary attack-surface problem.

If a LAN preview is needed later, add a read-only, redacted `/public/state`
rather than opening the existing endpoints.

## ADR-005: Push frames over a persistent raw TCP stream

**Status:** accepted, 2026-11-24.

The ring only needs a read-only visual feed. Rather than one HTTP request per
frame, the service listens on TCP 7802 and writes one `pixels × 3`-byte frame per
33 ms tick to every connected client (72 bytes on the default 24-LED ring). The
firmware keeps one `WiFiClient` open and reads exact `pixels × 3`-byte frames; a
short read drops the socket and triggers re-resolution/reconnect. The renderer
and preview remain in the service, so `/frame` and the stream still share one
`FrameRenderer.render` result.

**Measured:** the stream ran at ~29-30 fps versus ~22-23 fps with HTTP polling.

**Robustness:** the firmware keeps a 2 s stream-read timeout (system load or
App Nap can stall the app's 33 ms pump briefly) and paces LED updates to
`FRAME_INTERVAL_MS`, dropping already-buffered stale frames in favour of the
newest one. A local stream client is excluded from the stream's LAN counters.

**Tradeoffs:** a second LAN port must be allowed through the firewall; the
protocol has no per-frame error correction (a dropped TCP connection simply
reconnects); and the App must read `streamFrames`/`streamLastFrameAt` in
`/health`, falling back to `lanFrames` for older firmware. The App preview
continues to use `/frame`, which keeps its 30 fps local path independent.

## ADR-006: Standby motion and colour are separate axes

**Status:** accepted, 2026-11-24.

`orbit` and `rainbow` were two standby modes that rendered exactly the same
comet; only the colour differed. That made the user choose the same motion
twice and kept a duplicated branch in the renderer. Standby is now motion
(`dot` / `orbit` / `breathe`) × palette (`mono` / `rainbow` / `aurora` /
`ember`). Only `mono` exposes a colour well; the other palettes are curated, so
the colour picker cannot fight a preset.

**Tradeoff:** this ADR deliberately left the running states on their own
`colorMode` (solid/gradient/rainbow), so the app had two colour vocabularies:
one for the idle ring and one for active sessions. [ADR-008](#adr-008-one-palette-vocabulary-a-palette-is-a-value-not-a-macro)
folds both into one catalogue, so the two pickers now speak the same language.
`standby: "rainbow"` configs are migrated to `orbit` + `standbyPalette:
"rainbow"` so existing installs look unchanged.

## ADR-007: Effect previews use a synthetic loopback frame

**Status:** accepted, 2026-11-24.

The motion page needs to show effects that are not currently on the ring. The
app deliberately does not render them locally: `/preview?state=&effect=` builds
a one-agent synthetic snapshot and runs the same renderer, returning the usual
`pixels × 3`-byte frame. It never touches the live snapshot or the physical
ring's stream. The app used to point its rail at that URL; since ADR-010 the
rail still reads `/frame`, and the service mirrors the same preview there.

**Tradeoff:** one more loopback route and a second frame-fetch loop while the
motion page previews. In exchange, an effect preview cannot drift from the
hardware renderer, and previewing never changes what the real ring shows.

**Superseded in part by ADR-010 (2026-11-25):** previews now mirror to the
physical ring for a short TTL, by request; `GET /preview` remains the one-off
frame described here.

## ADR-008: One palette vocabulary; a palette is a value, not a macro

**Status:** accepted, 2026-11-25. Supersedes the colour halves of the v2 theme
model.

v2 had four overlapping colour systems: a theme preset (source colours + colour
mode + gradient target), a colour mode (solid/gradient/rainbow), a solid colour
source (state/source), and standby palettes with their own vocabulary. Only some
combinations reached the LEDs — with Mono / by state, picking Mint changed nothing
visible. Two bugs hid the rest: the renderer passed a single hex string to
`colorFor`, which expects a map, so **every custom source colour was ignored**;
and the app's motion page showed state-coloured dots even when the ring was
coloured by source or a preset. The palette page ended up with five theme tiles,
three mode tiles, a two-way state/source switch, six state wells and eighteen
source rows.

**Decision:** one `display.accent` value selects the running colour from a
single palette catalogue; the idle ring picks from the same catalogue (`mono` +
the curated ramps + `rainbow`). `state` and `source` are identity palettes;
`neon` / `sunset` / `mint` / `aurora` / `ember` are curated ramps whose stops
are spread around the ring; `rainbow` is the drifting hue wheel. Waiting / done
/ error always keep their `stateColors` entry. A palette is a value: selecting
one never rewrites another field. Themes, `colorMode`, `gradientTo`,
`solidColorBy` and `motion.tempo` are removed. There is no automatic v2 → v3
migration: a v2 config is read as a v3 one with missing fields falling back to
defaults (see [Configuration](configuration.md#migration)).

The app goes from five lighting sections to four. Colour and motion now share
the **States** section: one accent picker with only the colour wells that the
renderer actually reads, then one row per state with its effect and speed, and
finally the source list. The left rail summarises the accent and the attention
colours.

**Tradeoffs:**

- The “state colour fading to a chosen second colour” look is gone. Curated
  ramps provide gradient looks; identity palettes stay flat, which is what makes
  them readable on 6-LED arcs.
- The renderer resolves the accent per LED and needs the segment index, so
  `lightFor` takes `(segment, segments)`. Negligible at 24 LEDs / 30 fps.
- `stateColors` and `sources` remain maps, but their wells are now only shown
  where they are used: six wells for the state palette, three reminder wells for
  a ramp, and per-source wells under the source card (enabled by the source
  palette).
- One more dev-only app hook (`AGENTRING_BASE`) lets screenshots run against a
  lab service instead of the live ring.

## ADR-009: Detect agent wiring from manifests, not CLIs

**Status:** accepted, 2026-11-25. Partly superseded: the current build is
probe-only.

The Sources page needs to say whether an agent tool and its AgentRing bridge are
installed. The three options:

| Option | Tradeoff |
|---|---|
| Run each tool's CLI (`dsh plugin list`, …) | Authoritative, but slow, may initialize a profile or hang, and the output is not a stable API |
| Read the manifests each tool owns (chosen) | Cheap, offline, version-agnostic; heuristic and only as good as the files we know about |
| Infer from traffic only | Proves a working bridge, but shows nothing before the first session and cannot explain what is missing |

**Decision:** a registry of filesystem probes in `macos/Sources/AgentRing/EmbeddedService.swift`, one
per agent, served by the loopback-only `GET /sources`. The app re-reads the
report every 10 s. Activity is deliberately not part of the payload; the page
joins `/sources` with the sessions from `/state`.

The original design had probes report installed plus a bridge state
(`installed`, `missing`, `disabled`, `mismatch`, `manual`), `installable` and the
exact command, with `POST /sources/<id>/install` running whitelisted installers
for Codex and Claude. In the current build the probe is simpler: it reports
`detected`, `install.path`, and a bridge of `installed` or `missing` with
`kind: "hooks"`, `detail`, `installable: false` and no command. The page still
knows how to render `disabled` / `mismatch` / `manual` and a copyable command,
but no probe produces them yet. `POST /sources/<id>/install` returns `501`;
hooks are installed with `npm run install:codex` / `install:claude` /
`install:workbuddy`, and the DSH plugin with `dsh plugin`. In particular, the
running DSH profile is no longer parsed from host process arguments, so a plugin
installed in another profile is simply reported as `missing`.

**Tradeoffs:** detection is heuristic and only as good as the files each probe
reads (for example, WorkBuddy is detected from `~/.codebuddy/settings.json` only,
not `~/.workbuddy/settings.json`), external changes lag by up to the poll
interval, and installing a hook still needs the tool's own one-time trust
confirmation before it fires. A new agent needs a probe (and an installer if it
gets one-click support) rather than just an `/ingest` call; `/ingest` remains
the generic contract, and the probe only explains the setup.

## ADR-010: Effect previews mirror to the physical ring with a TTL

**Status:** accepted, 2026-11-25.

Auditioning an effect only on the screen was not enough: the user wants the
physical ring to show the same synthetic frame while choosing an effect. The app
therefore asks the service to hold a temporary preview override: while it is
active, `/frame` and the TCP stream all serve the synthetic frame;
`DELETE /preview` restores the live snapshot. The app refreshes the TTL (45 s
default, 15 s heartbeat) while the preview is open and clears it when the
preview closes, the section changes or the window disappears. An expired
override falls back to live, so a crashed client cannot pin the ring.

**Tradeoffs:** the ring stops showing live sessions while auditioning (the app
labels this), any loopback client can change what the ring shows (there is one
local user), and the frame source checks one expiry per tick. The preview still
runs through the normal renderer, so gamma, the current limit and night mode
apply exactly as they do live.

## ADR-011: One ring, one Mac, paired explicitly; mDNS only discovers addresses

**Status:** accepted, 2026-11-29.

With a second ring or a second Mac on the same LAN, the original design (a fixed
Bonjour service name `AgentRing` plus “take the first same-subnet address”) made
rings get claimed randomly: whoever answered first won, so in a team switching
Macs could connect to a colleague's ring and OTA/geometry hit whoever connected
last. mDNS only answers “who is advertising”, not “who owns this ring”.

| Option | Tradeoff |
|---|---|
| Fixed service name, pick the closest by RTT/signal (rejected) | Zero setup, but ownership is still a guess; unsolvable for two Macs on one desk |
| One random service name per Mac, pair by room/acoustics (rejected) | Unrealistic; needs extra sensors and a model |
| Explicit pairing plus stable identities (adopted) | One manual pairing per ring; afterwards deterministic, revocable and multi-ring; old firmware needs migration |

**Decision:** separate identity from ownership. Each ring derives a stable
`ring_id` from its MAC; each Mac persists a random `host_id`. Both exchange
identities through mDNS TXT records, but trust is only decided by the `secret`
handed out during pairing. Unpaired rings knock; only a Mac with an open pairing
window keeps the connection and lists the ring as a candidate, and the `pair`
line is sent only after the user picks it. Paired rings connect only to the Mac
whose TXT `id` equals their `pair_host`. The Mac persists `rings.json`, supports
several rings, identify and forget; forget tries the online `/unpair` first and
otherwise records `revoked` so the ring clears itself on its next connection. A
ring can also re-key a known `ring_id` when it presents a new secret; a revoke
clears the stored pairing on its next hello. Rings on firmware older than 0.10.0
keep receiving frames but are never auto-claimed; the service reports them as a
legacy entry named “Legacy ring” (tagged “Old firmware”) and points at the OTA.
The full protocol is in [`pairing.md`](pairing.md).

**Tradeoffs:** team users need one manual pairing (and one more per extra Mac); a
copied or restored `rings.json` can leave two Macs with the same `host_id`, in
which case the ring connects to whichever answers first (the docs say how to fix
it); the protocol is still unencrypted, keeping ADR-004's trusted-LAN posture: it
prevents mis-pairing and cross-talk, not an active attacker. In return, once
paired, ownership no longer depends on network timing, and OTA/geometry/identify
can be addressed per ring.
