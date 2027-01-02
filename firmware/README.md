# Firmware

[中文](README.zh.md) · [English](README.md)

`esp32/agentring_ring/` is an Arduino sketch for an ESP32-C3 driving 1–300
WS2812B pixels, laid out as a ring or a strip (default: 24-LED ring). The sketch
is split into small modules:

| File | Responsibility |
|---|---|
| `agentring_ring.ino` | Setup/loop, Wi-Fi provisioning portal, serial commands |
| `leds.h` / `leds.cpp` | RMT output and offline/config-mode fallbacks |
| `portal_ui.h` / `portal_ui.cpp` | Captive-portal HTML |
| `identity.h` / `identity.cpp` | MAC-derived `ring_id`, mDNS host/instance names, setup AP SSID |
| `ring_client.h` / `ring_client.cpp` | mDNS discovery, hello handshake, pairing state machine and persistent TCP frame stream |
| `geometry.h` / `geometry.cpp` | NVS-backed pixel count and ring/strip shape |
| `config.h` | Board/host/timing defaults |

- LED data: **GPIO10**
- Onboard LED: GPIO3 (not driven)
- Frame format: `pixels * 3` bytes RGB from the service's TCP frame stream
  (port 7802); the ring announces `pixels`/`shape` on connect
- Geometry: stored in NVS, set in the setup portal or with `geometry 60 strip`
  (default 24 / ring)
- Wi-Fi: NVS credentials + SoftAP/captive-portal provisioning; serial fallback
- Pairing: since firmware 0.10.0 a ring is paired once in the app (the Mac hands
  out a secret stored in NVS). While unpaired it breathes blue and shows up in the
  pairing window; three power cycles within ten seconds clear the pairing; serial
  `pair` / `pair clear` inspect and clear it
- LED feedback: two fast startup laps, two-dot Wi-Fi search, an amber link-lost
  comet after 1.5 s without a frame, then all LEDs off 30 s later until the
  stream returns; a freshly paired ring stays dark for a 5 s grace period while
  it reconnects

See [docs/hardware.md](../docs/hardware.md) for wiring, power, build and flash
instructions.


## Pairing endpoints

| Method and path | Meaning |
|---|---|
| `GET /pair` | `{"id":"65123456","host":"<pair_host>","paired":true,"fw":"0.10.5"}` |
| `POST /identify` | blink five times, reply `{"ok":true}` (requires `X-AgentRing-Token`) |
| `POST /unpair` | clear the pairing, restart after 1 s (requires the token) |

See [docs/pairing.md](../docs/pairing.md) for the protocol.

## OTA updates

The App Store build uses the `min_spiffs` partition layout: two 1.92 MB app slots
plus the OTA data sector. The firmware listens on `:8080` for a token-protected
`POST /ota` with a raw application image and writes it to the inactive slot via
`Update`. `GET /version` returns `AGENTRING_FW_VERSION` (currently `0.10.5`). The
macOS app sends the official manifest image and verifies its SHA-256 before
upload. USB migration is needed once from an older `huge_app` image; after that,
updates are Wi-Fi only.

## Geometry endpoint

The ring's LAN server (port 8080) exposes the LED geometry for the app and for
scripts:

```text
GET  /geometry                        -> {"pixels":24,"shape":"ring"}
POST /geometry?pixels=60&shape=strip  -> persist to NVS and reset the stream
```

`POST` requires the same `X-AgentRing-Token` header as OTA. The app exposes this
from a ring's row menu as **Edit LEDs…** (or the **LEDs** row when no ring has
been paired yet); it sends the request and reads the result back.

## Release build and hosting

The app downloads the official images over Wi-Fi OTA (and the web flasher serves
them to a blank board). Build and publish both the normal app image and the full
recovery image with a SHA-256 manifest:

```sh
node scripts/build-firmware.mjs --public-dir ../web/public/agentring/firmware
```

This writes `manifest.json` plus `agentring-<version>-app.bin` (offset
`0x10000`, keeps NVS/Wi-Fi) and `agentring-<version>-merged.bin` (offset `0x0`,
blank board/recovery). The manifest is published at
`https://ainx.ink/agentring/firmware/manifest.json`.

Compile check:

```sh
arduino-cli compile \
  --fqbn "esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs" \
  esp32/agentring_ring
```
