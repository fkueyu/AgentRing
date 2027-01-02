# Ring pairing protocol

[中文](pairing.zh.md) · [English](pairing.md)

This document is the pairing contract between the firmware and the macOS app.
Change this first, then both ends.

## 1. Problem

A LAN can host several Macs and several rings. Both ends used to rely on the
Bonjour service name `AgentRing` plus "take the first address in the subnet", so
whichever Mac answered first claimed the ring. In a team, switching Macs could
connect to a colleague's ring, and OTA/geometry could hit whoever connected last.
mDNS only answers "who is advertising", not "who owns this ring".

**Goals:** every ring has a stable identity and is paired once with one Mac,
explicitly; afterwards it only talks to that Mac.
**Non-goals:** defending against active attackers (ADR-004's trusted-LAN posture
still applies); team visibility (seeing colleagues' state) is a product decision
and is not implemented. Prerequisite: one broadcast domain, mDNS multicast
allowed, AP/client isolation off.

## 2. Identity

| Object | Rule | Example |
|---|---|---|
| `ring_id` | The last 4 MAC bytes (`mac[2..5]` of `ESP.getEfuseMac()`, i.e. the last OUI byte plus the 3-byte serial), formatted as 8 lowercase hex characters. The Mac passes it through verbatim | `c18e1234` |
| Ring mDNS hostname | `agentring-<ring_id>.local` | `agentring-65123456.local` |
| Ring mDNS instance | `AgentRing-<ring_id>` | `AgentRing-65123456` |
| Ring setup AP SSID | `AgentRing-<ring_id>` | `AgentRing-65123456` |
| `host_id` | UUID v4 generated on the Mac's first start, lowercase with hyphens, persisted | `9f1c…` |
| `host_name` | `Host.current().localizedName`, re-read each launch, not persisted | `pengyu's MacBook Pro` |

`ring_id` has to tell apart rings from the same batch. Firmware 0.10.0 and older used
the low 32 bits of the MAC, which are the OUI plus the first serial byte, so two
consecutive chips produced the same id. The Mac keys `rings.json` by id, so pairing the
second ring overwrote the first. New firmware uses the last 4 MAC bytes. A ring's id
changes when it upgrades, so on a `state=paired` hello with an unknown id the app looks
the record up by secret and moves it to the new id, keeping the name and paired date. If
the secret is unknown too, the app replies `revoke` so the ring drops the stale pairing
instead of retrying forever.

### mDNS advertising

Ring `_agentring._tcp` TXT:

| key | value |
|---|---|
| `id` | `ring_id` |
| `px` | current pixel count |
| `sh` | `ring` or `strip` |
| `fw` | firmware version, e.g. `0.10.0` |
| `st` | `paired` or `unpaired` |

Mac `_agentring._tcp` TXT:

| key | value |
|---|---|
| `id` | `host_id` |
| `name` | `host_name` (truncated to 60 UTF-8 bytes so the TXT record stays valid) |
| `v` | `2` |

TXT is for **address discovery only** and never decides trust; trust comes from
the secret check.

## 3. Persistence

### Ring NVS (Preferences namespace `agentring`)

| key | type | meaning |
|---|---|---|
| `pair_host` | string | `host_id` of the paired Mac; empty = unpaired |
| `pair_secret` | string | 32 lowercase hex characters (16 random bytes), pushed by the Mac |
| `boot_count` | uchar | power-cycle reset counter, see §8 |

`pair_name` is not stored on the ring: display names live on the Mac
(`rings.json`).

### Mac files (`~/Library/Application Support/AgentRing/`; the legacy `~/.agentring` path is used if it exists)

`identity.json`:

```json
{ "version": 1, "hostId": "9f1c2b7e-4a3d-4f1e-9a2b-12ab34cd56ef" }
```

`rings.json`:

```json
{
  "version": 1,
  "rings": [
    {
      "id": "65123456",
      "name": "My ring",
      "secret": "0123456789abcdef0123456789abcdef",
      "pixels": 24,
      "shape": "ring",
      "lastIp": "192.168.20.229",
      "pairedAt": "2026-11-29T23:30:00Z",
      "lastSeen": "2026-11-29T23:31:02Z"
    }
  ],
  "revoked": [
    { "id": "a1b2c3d4", "until": "2026-12-06T23:30:00Z" }
  ]
}
```

- `rings` are authorized rings; `revoked` holds ids removed in the app while the
  ring was offline, kept for 7 days and dropped on the next write once expired.
- `secret` is 16 bytes from the system CSPRNG (`SystemRandomNumberGenerator`),
  written with an atomic replace (`Data.write(options: .atomic)`).

## 4. TCP frame stream handshake (7802, `_agentring._tcp`)

The frame stream keeps ADR-005: after connecting, one line of UTF-8 text as a
hello (ending in `\n`), then `pixels*3` RGB frame bytes. Lines are at most 160
bytes. Parsing scans `key=value` tokens and ignores unknown fields.

### 4.1 Ring → Mac hello

```
AGENTRING hello 2 id=<ring_id> pixels=<n> shape=<ring|strip> fw=<ver> state=paired secret=<32hex>
AGENTRING hello 2 id=<ring_id> pixels=<n> shape=<ring|strip> fw=<ver> state=unpaired
AGENTRING hello 2 id=<ring_id> pixels=<n> shape=<ring|strip> fw=<ver> state=probe
AGENTRING hello 1 pixels=<n> shape=<ring|strip>
```

The last line is the old (v1) firmware hello; v1 clients never receive a text
reply (see §6).

### 4.2 Mac → ring

| line | meaning |
|---|---|
| `AGENTRING ok` | verified; frame bytes start at the next byte |
| `AGENTRING wait` | unpaired, pairing window open, connection kept while the user chooses |
| `AGENTRING reject` | refused; the connection is closed afterwards |
| `AGENTRING revoke` | the Mac considers this id's pairing invalid (revoked list or secret mismatch); the ring must clear its pairing |
| `AGENTRING pair host=<host_id> secret=<32hex>` | pairing approved; the ring saves it, replies `paired`, then reconnects |

To confirm pairing, the ring sends back one line, `AGENTRING paired`. The Mac
then writes `rings.json`, replies `AGENTRING ok`, and closes the connection; the
ring reconnects through the "paired" flow.

### 4.3 Mac decision order

For every v2 hello:

1. `state=paired`:
   - a revoked id (`revoked` list) → `revoke` then close;
   - look up `rings` by id; if absent, look up by `secret` (rekey) and move the
     record to the new id, keeping its name and paired date;
   - a hit with a matching secret → send `ok`, mark ready, and stream frames
     using the hello's `pixels/shape`;
   - a hit with a mismatched secret → `revoke` then close;
   - no record and no secret match → `revoke` then close (not `reject`), so the
     ring clears its stale pairing instead of retrying forever.
2. `state=unpaired`: if the pairing window is open → register a candidate
   (id/ip/pixels/shape/connection), send `wait`, keep the connection; if the
   window is closed → `reject` then close.
3. `state=probe`: if `rings` contains this id → send `ok` and close immediately
   (a probe; no frames); otherwise `reject` then close. This is only the fallback
   for rings that cannot read the Mac's TXT record.
4. A line that is not a parsable v2 hello but starts with `AGENTRING hello 2` or
   contains `state=` → `reject` then close (never mistake it for legacy).
5. Any other unparsable hello line, or no hello within 1 s → treat the client as
   a legacy client (`pixels` from the line if present, otherwise 24/ring), stream
   frames, show it as a `legacy=true` entry in health, **send no text**, and do
   not write it to `rings`.

### 4.4 Ring behavior

- Paired: first try the cached target — connect to the last known IP, send a
  `state=probe` hello, expect `ok`, then reconnect with a `state=paired` hello
  (a fast path that avoids mDNS when the AP filters multicast). If that fails,
  call `MDNS.queryService("agentring","tcp")`, connect to the instance whose TXT
  `id == pair_host`, send a `state=paired` hello, read one reply line: `ok` →
  enter the frame loop; `revoke`/`revoked` → clear the pairing; `reject` or no
  reply → retry with backoff. The `probe` hello is only used when no TXT record
  can be read at all, at most once every 10 s.
- Unpaired: scan candidate Macs in the same subnet every 5 s (at most 8, one at
  a time, 1.5 s connect timeout), send a `state=unpaired` hello, read one line:
  - `wait` → keep the connection, wait for `pair`/`reject` or a 200 s timeout;
  - `pair host=… secret=…` → save to NVS, reply `AGENTRING paired`, blink white
    three times, close, and restart the "paired" flow;
  - `reject` → move on to the next candidate.
- Discovery retry backoff: 1 s, 2 s, 4 s, then 5 s cap
  (`AGENTRING_DISCOVER_RETRY_MS`).
- Once connected, 3 consecutive frame-read failures (`OFFLINE_AFTER_FAILURES`)
  drop the socket and trigger re-discovery. A frame older than 1.5 s
  (`APP_LINK_FRESH_MS`) starts the link-lost comet; 30 s without a fresh frame
  (`APP_DISCONNECT_LED_MS`) turns the LEDs off until the stream returns. After a
  successful pairing the ring stays dark for a 5 s grace period
  (`AGENTRING_PAIR_GRACE_MS`) while it reconnects.

### 4.5 Timing

| constant | value |
|---|---|
| Mac waits for hello | 1000 ms (then treated as a legacy client) |
| Mac waits for the `paired` confirmation | 8000 ms |
| Mac keeps a candidate | 180 s |
| pairing window | 120 s default, 30–600 s allowed |
| ring waits for a hello reply | 2500 ms (`AGENTRING_HELLO_REPLY_TIMEOUT_MS`) |
| ring connect timeout | 1500 ms per candidate |
| ring knock interval | 5000 ms |
| ring waits for `pair`/`reject` | 200 000 ms (`AGENTRING_PAIR_WAIT_TIMEOUT_MS`) |
| ring re-discovery backoff | 1 s → 2 s → 4 s → 5 s cap |
| ring probe fallback | at most once every 10 s, only when no TXT is visible |
| ring frame-read failure threshold | 3 consecutive failures |
| link-loss animation delay | 1500 ms without a fresh frame; LEDs off after 30 s |
| post-pair reconnect grace | 5000 ms |

## 5. Multiple rings and geometry

- One Mac can pair several rings; `rings[]` in `/health` is the single source of
  truth.
- Each client uses its own hello `pixels/shape`; the Mac's 30 fps pump renders
  once per distinct **(pixels, shape)** pair and distributes frames by that pair.
  The renderer maps layout from the shape, so two shapes cannot share one frame
  even at the same pixel count.
- Editing geometry uses the ring's HTTP `POST /geometry` (the ring is the source
  of truth for its geometry); the next hello carries the new geometry.
  `rings[].pixels/shape` on the Mac is only the snapshot from the last hello.

## 6. Legacy firmware

- Rings on firmware older than 0.10.0 send no v2 hello; they can still connect
  and receive frames (a single-ring user does not go dark after updating the
  app). The Mac sends no text, does not register them as paired, and reports a
  `legacy=true` entry in `/health` named “Legacy ring”.
- The app shows that entry with an “Old firmware” tag and guides the user
  through OTA; after updating, the ring must be paired once.
- `AGENTRING_OTA_TOKEN` is still the single global constant
  (`agentring-ota-2026`) for OTA, identify, unpair and geometry; P2 tightens it
  to a per-ring token.

## 7. Failures and edges

| situation | behavior |
|---|---|
| Ring cannot find the `pair_host` TXT record | retry with 1→2→4→5 s backoff; probe fallback when no TXT is visible (≤ once per 10 s); link-lost comet after 1.5 s without a fresh frame, LEDs off after 30 s |
| Ring removed in the app while offline | Mac records `revoked` (7 days); on the next connection the ring receives `revoke`, clears its pairing and becomes unpaired |
| Secret mismatch (`rings.json` copied/restored) | Mac replies `revoke`; the ring clears its pairing and must pair again |
| Two Macs restored from one backup share a `host_id` | the ring connects to whichever answers first; the docs say to "forget + pair again" to fix it |
| Ring repeatedly `reject`ed (other Macs in the team) | keep scanning; the pairing state does not change |
| The Mac sleeps | the ring goes offline; it reconnects automatically when the Mac wakes |
| Enterprise AP/client isolation | all discovery fails; the docs give `dns-sd -B _agentring._tcp local.` and `nc -vz <ip> 8080` diagnostics |
| Repeated `revoke` | one is enough to clear the pairing; no accumulation needed |

## 8. Reset and unpair

- **Forget a ring in the app**: the Mac calls the ring's `POST /unpair` (token)
  with a 10 s timeout. Because the ring reboots immediately after answering, that
  response is often lost; the Mac then asks `GET /pair` (a few retries) whether
  the ring still holds a pairing. If the ring is reachable — either way — the
  record is removed and the reply reports `ringReachable: true`. Otherwise the
  record is removed and `revoked` is written; the ring clears itself the next
  time it connects and receives `revoke`.
- **Offline reset (new owner/new Mac)**: cut power and plug back in three times
  within 10 seconds. Implementation: on boot, NVS `boot_count += 1`; if ≥ 3 →
  clear the pairing, `boot_count = 0`, restart; otherwise a 10 s timer clears
  `boot_count`. A normal OTA reboot happens more than 10 s after boot and does
  not count.
- **Serial console**: `pair` shows pairing state; `pair clear` clears the
  pairing and restarts.
- Idle unpaired ring: blue breathing (`showPairingWait`); pairing succeeds: white
  blink three times (`showPairingDone`).

## 9. Ring HTTP (8080, `X-AgentRing-Token: agentring-ota-2026`)

| method and path | meaning |
|---|---|
| `GET /pair` | `{"id":"65123456","host":"<pair_host>","paired":true,"fw":"0.10.5"}` |
| `POST /identify` | blink five times (about 3 s), reply `{"ok":true}` |
| `POST /unpair` | clear the pairing, reply `{"ok":true}`, restart after 1 s |

The existing `GET /version`, `GET /geometry`, `POST /geometry` and `POST /ota`
behave as before. `POST /geometry`, `POST /ota`, `POST /identify` and
`POST /unpair` all require the `X-AgentRing-Token` header; `GET /version`,
`GET /pair` and `GET /geometry` are read-only and unauthenticated on the LAN.

## 10. macOS loopback HTTP (7801, loopback only)

| method and path | meaning |
|---|---|
| `GET /health` | adds `hostId`, `hostName`, `pairing:{open,until,candidates[]}`, `rings[]`; old fields kept |
| `GET /rings` | `{"rings":[…],"hostId":"<host_id>"}` |
| `GET /pairing` | `{"open":bool,"until":…,"candidates":[…]}` |
| `POST /pairing/open` | body `{"seconds":120}`, opens the window (clamped 30–600, default 120), replies the full pairing payload |
| `POST /pairing/close` | closes the window; every candidate is `reject`ed and closed |
| `POST /pairing/accept` | body `{"id","name"}`, sends `pair`, waits for `paired`, persists, replies `{"ok":true,"ring":{…}}`; failures reply `{"ok":false,"error":…}` (400) or 503 when the service is not running |
| `POST /rings/unpair` | body `{"id"}`, see §8; replies `{"ok":true,"removed":…,"ringReachable":bool}` |
| `POST /rings/rename` | body `{"id","name"}`; replies `{"ok":true,"ring":{id,name,pixels,shape}}` |
| `POST /rings/identify` | body `{"id"}`; calls the ring's `POST /identify` to blink five times; replies `{"ok":true}` or 400 |

`rings[]` items: `{id,name,pixels,shape,connected,ip,lastFrameAt,lastSeen,legacy}`.
`pairing.candidates[]` items: `{id,pixels,shape,ip,firmware,connectedAt}`.
`connected` = a ready client exists right now; `ip` is the most recent connection
address.

## 11. Acceptance matrix

| # | scenario | expected |
|---|---|---|
| 1 | Unpaired ring + app pairing window | the candidate appears in the window; after choosing it the ring blinks white three times, the record appears in `rings[]`, and frames start |
| 2 | Two Macs and two rings on one LAN | each Mac drives its own ring; swapping does not cross |
| 3 | Old firmware (before 0.10.0) | receives frames; listed as “Legacy ring” with an “Old firmware” tag; never auto-claimed |
| 4 | Forget an online ring in the app | the ring clears its pairing and becomes unpaired; the record is removed |
| 5 | Forget an offline ring in the app | the record is removed; the ring receives `revoke` on its next connection and becomes unpaired |
| 6 | Three power cycles within 10 s | a paired ring clears its pairing and becomes unpaired |
| 7 | Unplug the Mac's network / sleep it | the ring shows the offline animation within 30 s; it reconnects when the Mac is back |
| 8 | Two rings with different pixel counts | each gets frames of the right length; previews and effects do not cross |
| 9 | Identify | the chosen ring blinks five times; other rings are unaffected |

End-to-end fake-ring test: `python3 scripts/pairing_e2e.py`. The script starts a
fake ring with the standard library and runs the whole flow "window closed →
reject, window open → knock → candidate → pair → frames → reconnect →
forget/revoke → legacy frames". It uses ports 1801/1802 by default; override with
`AGENTRING_E2E_HTTP_PORT` / `AGENTRING_E2E_STREAM_PORT`. `--keep-data` keeps the
temporary data directory, `--verbose` prints detailed logs.

## 12. Open items (P2)

- Per-ring OTA/geometry token (currently one global constant; P2 derives it from
  the pairing secret).
- `revoked` expiry cleanup runs on the next `rings.json` write; the UI does not
  yet explain why a ring was revoked.
- Team visibility (whether colleagues may see "this ring is online/busy") is a
  product decision; off by default.
