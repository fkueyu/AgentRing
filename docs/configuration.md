# Configuration and HTTP API

[中文](configuration.zh.md) · [English](configuration.md)

The embedded service owns all display behaviour. It stores its state under
`~/.agentring/` when that path already exists, otherwise under
`~/Library/Application Support/AgentRing/`:

| Path | Purpose |
|---|---|
| `config.json` | v3 display/layout/motion/source configuration |
| `state.json` | last session snapshot, restored after a service restart |
| `rings.json` | paired rings, secrets and the revoke list |
| `identity.json` | this Mac's `hostId` (UUID v4) |
| `hook.sh` / `hook.log` | shared Codex/Claude/WorkBuddy hook shim and its short trace log |

## Configuration groups

`POST /config` (and `PATCH /config`) accepts a v3 object. Every missing field
falls back to its **default**, not to the current value, so callers must send
the whole object — the macOS app does. The service sanitizes the result, writes
it atomically and replies with the sanitized config. Every field is read as a
plain value: there is no “did the caller mean to change this?” heuristic and no
theme that rewrites unrelated fields.

### Display

| Key | Range / values | Default | Notes |
|---|---|---|---|
| `accent` | `state`, `source`, `neon`, `sunset`, `mint`, `aurora`, `ember`, `rainbow` | `state` | Colour of a **running** session; see [Palettes](#palettes) |
| `rainbowSpeed` | 0–2 | 0.35 | Hue travel of the `rainbow` accent |
| `brightness` | 0.05–1.0 | 0.5 | Global after-gamma scale |
| `standby` | `dot`, `orbit`, `breathe` | `dot` | Idle motion while no session is active |
| `standbyPalette` | `mono`, `neon`, `sunset`, `mint`, `aurora`, `ember`, `rainbow` | `mono` | Idle colour; only `mono` uses `standbyColor` |
| `standbySpeed` | 0.2–3.0 | 1.0 | Speed of the standby animation; independent of motion speeds |
| `standbyColor` | `#rrggbb` | `#b4beff` | Colour for the `mono` standby palette |
| `gamma` | 0.8–2.6 | 1.0 | >1 deepens shadows and hardens transitions |
| `currentLimitMa` | 300–2000 | 900 | Frame is scaled down when estimated draw exceeds this |
| `nightMode.enabled` | boolean | false | |
| `nightMode.startMinute` / `endMinute` | 0–1439 | 23:00–07:00 | Minute of day |
| `nightMode.brightness` | 0.02–0.5 | 0.08 | Lower bound inside the window; the app's slider exposes 0.02–0.40 |

### Layout

| Key | Range / values | Default | Notes |
|---|---|---|---|
| `mode` | `split`, `focus`, `rotate` | `split` | |
| `maxAgents` | 1–8 | 4 | More segments than this are hidden |
| `gapLeds` | 0–3 | 1 | Dark LEDs between segments |
| `showIdle` | boolean | false | Whether idle sessions take a segment |
| `rotateSeconds` | 3–60 | 8 | Only used by `rotate` |

### Motion

| Key | Range / values | Default |
|---|---|---|
| `speeds.<state>` | 0.2–3.0 | 1.0 |
| `effects.thinking` | `breathe`, `comet` | `breathe` |
| `effects.tool` | `breathe`, `comet`, `pulse` | `comet` |
| `effects.editing` | `patches`, `pulse` | `patches` |
| `effects.waiting` | `breathe`, `blink` | `breathe` |
| `effects.done` | `flash`, `solid` | `flash` |
| `effects.error` | `blink`, `solid` | `blink` |
| `doneHoldSeconds` | 2–30 | 8 |
| `staleMinutes` | 2–60 | 10 |

`comet` is shown as Orbit and `patches` as Raindrops; `flash` and `blink` both
read as Flash. `solid` (Steady) is kept only for done/error. An effect that is
not allowed for a state (or was removed) falls back to that state's default.

Each state has its own `speeds.<state>` multiplier, edited per row in the app's
state table. `display.standbySpeed` is independent: standby does not use the
motion speeds. `doneHoldSeconds` and `staleMinutes` are real seconds/minutes and
are not scaled.

### Palettes

![Lighting → States](images/settings-states.png)

One colour vocabulary serves the running ring and the idle ring. A palette is a
**value**, not a macro: selecting one never rewrites colours, speeds or any
other field.

| Id | Label | Kind | Used by | Notes |
|---|---|---|---|---|
| `state` | 状态色 | identity | accent | State colours from `stateColors` |
| `source` | 来源色 | identity | accent | Per-tool colour from `sources` |
| `mono` | 单色 | mono | standby | Uses `standbyColor` |
| `neon` | 霓虹 | ramp | both | `#00e5ff → #7c4dff → #ff2d95` |
| `sunset` | 日落 | ramp | both | `#ff3d6e → #ff7a45 → #ffd166` |
| `mint` | 薄荷 | ramp | both | `#2ec4b6 → #4cc9f0 → #a8e6cf` |
| `aurora` | 极光 | ramp | both | `#2dd4bf → #38bdf8 → #818cf8 → #a855f7` |
| `ember` | 暖光 | ramp | both | `#ffe2a8 → #ffb56b → #ff7a59 → #ff5e7a` |
| `rainbow` | 彩虹 | hue | both | Hue wheel; speed from `rainbowSpeed` |

Waiting, done and error always use `stateColors` even when a ramp or rainbow is
selected for running sessions.

### Sources and state colours

`sources` maps a source id to `{enabled, color}`. `stateColors` maps the six
state ids (`thinking`, `tool`, `editing`, `waiting`, `done`, `error`) to hex
colours. Unknown sources use `#8c8ca0`; unknown state colours fall back to the
built-in defaults.

### Migration

The current config version is 3. The embedded service reads an existing v3
`config.json`; there is no v1/v2 migration code. Missing fields fall back to
their defaults and unknown keys are dropped on the next write. The only legacy
value that is still recognised is `standby: "rainbow"`, which sanitizes to
`standby: "orbit"` with `standbyPalette: "rainbow"`. Back up
`~/.agentring/config.json` before moving an old config.

## Source detection

![Sources](images/settings-sources.png)

`GET /sources` answers two questions per agent tool: is the tool installed, and
is AgentRing connected? Detection is advisory and filesystem-first; it never
installs or edits anything.

| Tool | Installed when | Bridge |
|---|---|---|
| `dsh` | `~/.dsh` exists | the profile `package.json` lists an AgentRing bundle or `node_modules/@local/agentring-dsh` exists |
| `codex` | `~/.codex` exists | `~/.codex/hooks.json` contains `agentring` |
| `claude` | `~/.claude` exists | `~/.claude/settings.json` contains `agentring` |
| `workbuddy` | `~/.codebuddy` exists | `~/.codebuddy/settings.json` contains `agentring`; the installer also writes the desktop app's `~/.workbuddy/settings.json`, but the probe does not read that file |

`bridge.state` is `installed` or `missing` (the page also knows how to show
`disabled`, `mismatch` and `manual`, but the current probe never reports them).
The embedded probe reports `installable: false` and no `command`; hook
installation is a repo command (`npm run install:codex` /
`npm run install:claude` / `npm run install:workbuddy`), and
`POST /sources/<id>/install` returns `501` in this build. The page still shows
the detected status, source toggles and colours. Adding an agent later means a
probe in `macos/Sources/AgentRing/EmbeddedService.swift`, plus its entry in
`SourcesTab.knownIDs` and the default `sources` map in `RingConfig`.

Example:

```json
{
  "checkedAt": 1795576755074,
  "entries": [
    {
      "id": "codex",
      "detected": true,
      "install": { "path": "/Users/me/.codex", "running": false },
      "bridge": {
        "state": "installed",
        "kind": "hooks",
        "detail": "Codex hooks detected",
        "installable": false
      }
    }
  ]
}
```

## Effect previews

![Effect preview](images/settings-preview-sync.png)

The States page auditions one state/effect at a time. `POST /preview` with
`{state, effect, ttlMs}` stores a temporary override in the service: `/frame`
and the physical ring show exactly what the app renders. The default TTL is 45 s
(clamped to 1 s–10 min); the app refreshes it every 15 s while the preview is
open and sends `DELETE /preview` when the preview closes, the section changes or
the window disappears. An expired override falls back to the live snapshot even
if the client crashed. `GET /preview` returns a one-off frame that does not
change what the ring shows.

## HTTP API

| Method | Path | Description |
|---|---|---|
| GET | `/state` | Sessions, active count and timestamps; add `?config=1` to include config |
| GET | `/config` | Full v3 configuration |
| GET | `/capabilities` | Effect and palette IDs, labels, swatches and defaults (`version: 2`) |
| GET | `/sources` | Install and connection status per registered agent; loopback only |
| POST | `/sources/<id>/install` | Returns 501 in this build; hooks are installed from the repo |
| POST, PATCH | `/config` | Full v3 object; sanitized, persisted and echoed back |
| POST | `/config/reset` | Restore the service-owned defaults |
| POST | `/ingest` | Unified event: `{source, event, session_id, cwd, tool, kind, message}` |
| POST | `/ingest?source=codex` | Raw Codex/Claude/WorkBuddy hook payload; mapped by the service |
| POST | `/forget` | Remove one session (`{sessionId}`) or all (`{all:true}`) |
| POST | `/demo` | `{enabled:true}` swaps in three synthetic sessions for demos/review; `{enabled:false}` restores live state |
| GET | `/frame` | Latest frame: `pixels × 3` bytes RGB (`content-length: pixels*3`; 72 bytes for 24 LEDs) |
| GET | `/preview?state=&effect=` | One-off `pixels × 3` synthetic frame; 400 on an unknown state/effect; loopback only |
| POST | `/preview` | Mirror `{state, effect, ttlMs}` to the ring until the TTL expires; replies `{ok, state, effect, expiresAt}`; loopback only |
| DELETE | `/preview` | Drop the preview and restore the live frame (204); loopback only |
| OPTIONS | any | Preflight; replies 204 |
| GET | `/rings` | `{rings, hostId}`; rings include paired and legacy entries |
| GET | `/pairing` | `{open, until, candidates[]}` |
| POST | `/pairing/open` | `{seconds}` opens the pairing window (30–600 s, default 120); returns the pairing payload |
| POST | `/pairing/close` | Closes the window and rejects unfinished candidates |
| POST | `/pairing/accept` | `{id,name}` pairs the chosen candidate; persists after the ring confirms; 400/503 on failure |
| POST | `/rings/unpair` | `{id}` forgets a ring: online it calls the ring's `/unpair`, offline it records `revoked`; replies `{ok, removed, ringReachable}` |
| POST | `/rings/rename` | `{id,name}` renames a ring; replies `{ok, ring:{id,name,pixels,shape}}` |
| POST | `/rings/identify` | `{id}` blinks the ring five times; 400 if the ring is not reachable |
| GET | `/health` | Liveness, service version, session count, frame/stream counters, `hostId`/`hostName`/`pairing`/`rings[]` and the active preview |
| TCP | `:7802` | Raw frame stream: `pixels × 3` bytes per tick (~30 fps), one connection |
| HTTP | ring `:8080` | `GET /version`, `GET /pair`, `GET /geometry`, token-protected `POST /geometry`, `POST /ota`, `POST /identify`, `POST /unpair` (`X-AgentRing-Token`); Wi-Fi/LAN only |

`/capabilities` returns `{version: 2, standby, accents, standbyPalettes,
effects}`. `accents` and `standbyPalettes` are option lists:

```json
{
  "default": "state",
  "options": [
    { "id": "neon", "label": "霓虹", "kind": "ramp", "blurb": "青蓝到品红",
      "colors": ["#00e5ff", "#7c4dff", "#ff2d95"] }
  ]
}
```

`kind` is `state`, `source`, `mono`, `ramp` or `hue`; the app uses it to decide
whether a tile shows discrete dots or a gradient strip, and whether colour wells
are meaningful.

`/health` also exposes `ok`, `version`, `sessions`, `demo`, `port`, `pixels`,
`shape`, `preview` (the active preview state or `null`), `frames`, `lanFrames`,
`lanLastFrameAt`, `lanLastFrameFrom`, `lastFrameAt`, `lastFrameFrom`, `hostId`,
`hostName`, `pairing:{open, until, candidates[]}` and `rings[]` (items:
`id,name,pixels,shape,connected,ip,lastFrameAt,lastSeen,legacy`), plus
`streamClients`, `streamFrames`, `streamLastFrameAt` and `streamLastFrameFrom`.
The `lan*` counters are always `0` / `""` (kept for compatibility); the stream
counters are the live ones. The app prefers the stream counters for ring
liveness and uses `rings[]` for each ring's ownership and online state.

HTTP binds `127.0.0.1:7801` (loopback only). The raw frame stream binds
`0.0.0.0:7802` so the ESP32 can connect from the LAN. There is no authentication
or TLS. See [SECURITY.md](../SECURITY.md).

## Persistence and security

- Pairing identity lives in `identity.json` (`hostId`) and paired rings in
  `rings.json` (id/name/secret/pixels/shape/lastIp/pairedAt/lastSeen); ids removed
  while offline stay in `revoked` for 7 days. Both are written atomically.
  Formats: [pairing protocol](pairing.md#3-persistence).
- Configuration is written atomically on `POST /config` and on reset.
- Sessions are serialized to `state.json` 400 ms after an event; heartbeats are
  intentionally not persisted on every tick. A restart restores sessions from
  this file.
- The service runs inside the app; there is no daemon log or separate process
  to supervise. (`npm run install:app` can register an optional LaunchAgent for
  the direct-download build; the App Store build does not use it.)
- All `7801` routes, including `/state`, `/config`, `/sources`, `/frame`,
  `/health` and the preview and pairing endpoints, are loopback-only; the TCP
  stream on `7802` is read-only and LAN-visible.

## Tuning notes

The breathing effects bottom out near 3–4% of full scale, and the comet uses a
soft sub-LED head. These are deliberately tuned for an 8-bit WS2812 ring rather
than for a screen preview. Curated ramps use `(j + 0.5) / size` per LED, so a
one-LED arc still lands on the middle of a stop instead of a band edge.
