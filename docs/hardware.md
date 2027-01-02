# Hardware

[中文](hardware.zh.md) · [English](hardware.md)

For end-to-end installation (app, embedded service, hooks, provisioning and verification)
see [Installation](installation.md).

## Photos

![Front and back of the 24-LED ring](../hardware/photos/ring-front-back.webp)

The 24 × WS2812B ring, ESP32-C3 board and USB-C connector: LED side and back.
More: [vertical front/back](../hardware/photos/ring-front-back-vertical.webp) ·
[PCB dimensions](../hardware/photos/ring-dimensions.webp).

## Bill of materials

- ESP32-C3 development board (4 MB flash tested; native USB-Serial/JTAG).
- WS2812B ring or strip, 1–300 pixels (default: 24-LED ring), 5 V.
- A 5 V supply sized for the LED count: 24 LEDs at full white draw ~1.44 A, 60 LEDs ~3.6 A (never power the LEDs from 3.3 V).
- 330 Ω series resistor on DIN; 74AHCT125 level shifter recommended for 3.3 V → 5 V.
- 1000 µF electrolytic + 0.1 µF ceramic across the ring supply; common ground.

## Wiring

| Signal | Connection |
|---|---|
| Ring DIN | **GPIO10** on the ESP32-C3 |
| Onboard LED | GPIO3 (currently not driven) |
| Ring 5V | External 5 V supply positive |
| Ring GND | Supply negative + ESP32 GND |
| Ring DOUT | Not connected for a single chain |

Avoid strapping pins GPIO2/8/9 and the USB pins GPIO18/19. GPIO10 is the data
pin used by this build; change `LED_GPIO` in `config.h` if your board differs.

## Firmware layout

```text
firmware/esp32/agentring_ring/
├── agentring_ring.ino   setup/loop, provisioning, portal routes, serial commands
├── leds.h / leds.cpp    RMT WS2812B output and offline/config fallbacks
├── portal_ui.h/.cpp     captive-portal HTML, Wi-Fi and LED geometry
├── identity.h/.cpp      MAC-derived ring id, mDNS host/instance names, setup AP SSID
├── ring_client.h/.cpp   mDNS discovery, hello handshake, pairing state machine, TCP frame stream
├── geometry.h/.cpp      NVS-backed pixel count and ring/strip shape
└── config.h             optional compile-time Wi-Fi, static host, GPIO, timing
```

Wi-Fi is configured at runtime, not compiled in:

- On boot, credentials are loaded from NVS (with `WIFI_SSID` / `WIFI_PASS` in
  `config.h` as a compile-time fallback). With no credentials at all the device
  immediately starts a SoftAP named `AgentRing-<ring_id>` (8 lowercase hex
  characters, channel 6) and a captive portal at `http://192.168.4.1/`. With
  saved credentials it keeps retrying the network for 120 s
  (`AGENTRING_PORTAL_AFTER_MS`) before falling back to the portal.
- The portal scans 2.4 GHz networks, lets you pick by number or type a hidden
  SSID, asks for the LED shape and pixel count (default 24 / ring), then saves
  both and closes the AP.
- Serial fallback at 115200 baud:

```text
wifi / wifi set serial provisioning
wifi portal     start the SoftAP again
wifi status     show SSID / IP / RSSI / MAC (and the portal URL while it runs)
wifi clear      erase saved Wi-Fi
pair            show pairing state (alias: pair status)
pair clear      clear pairing and restart
geometry        show pixel count and shape
geometry 60 strip   set 1–300 pixels, ring or strip (persisted in NVS)
info            firmware, ring id, pairing, LED pin/count/shape, frame interval, Wi-Fi state
reboot
help            list the serial commands
```

`config.h` still supports `WIFI_SSID` / `WIFI_PASS` as a compile-time fallback
(an empty or placeholder value is ignored). `AP_PASSWORD` empty means an open
setup AP; set it if you want a password.

## Build and flash

End users should flash a blank board with the
[web flasher](https://ainx.ink/agentring/flash/); building below is for firmware
development. Use Arduino IDE 2.x with **esp32 by Espressif 3.x**, or the CLI
bundled with the IDE:

```sh
CLI="/Applications/Arduino IDE.app/Contents/Resources/app/lib/backend/resources/arduino-cli"
FQBN="esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs"

"$CLI" compile --fqbn "$FQBN" firmware/esp32/agentring_ring
"$CLI" upload -p /dev/cu.usbmodemXXXX --fqbn "$FQBN" firmware/esp32/agentring_ring
```

- **USB CDC On Boot: Enabled** is required for `Serial` over the native USB port.
- **min_spiffs** gives two 1.92 MB app slots for Wi-Fi OTA; the image uses about 55%.
- The board auto-resets into the ROM bootloader; if upload stalls at
  “Connecting…”, hold BOOT and tap RST.
- `Serial` is 115200. The boot banner prints `AgentRing ring firmware`, `fw: 0.10.5
  ring id: …`, `LED: GPIO10 x24 (ring), frame 33ms` and the command list.

## Troubleshooting

| Symptom | Check |
|---|---|
| Ring stays dark | 5 V supply, common ground, DIN on GPIO10, 330 Ω, `info` over serial |
| Ring shows blue breathing instead of agent colours | Blue breathing means unpaired: open **Pair a ring…** in the app. If it is paired but still breathes blue, `curl http://<mac>:7801/health` — `streamClients` should be 1 and `streamFrames` should grow ~30/s; allow TCP 7802 through the firewall |
| No candidates in the pairing window | Mac and ring on the same 2.4 GHz subnet, mDNS multicast allowed, AP client isolation off; diagnose with `dns-sd -B _agentring._tcp local.` and `ping <ring-ip>`; update the app and firmware if the ring is old |
| Still unpaired after a firmware update / still listed as legacy | firmware older than 0.10.0 sends no v2 hello; OTA to 0.10.0 or later (currently 0.10.5) from the app, then reopen the pairing window |
| Ring not found after moving the Mac | mDNS chooses a same-subnet IPv4; if the Mac moved networks or multicast is filtered, set `AGENTRING_HOST` in `config.h` and rebuild the firmware |
| Portal does not pop up | Connect to `AgentRing-<ring_id>`, open `http://192.168.4.1/` manually |
| Upload can’t find the board | Replug USB; use a data cable; check `/dev/cu.usbmodem*` |
| Colours look swapped | Verify the RGB → GRB conversion; the code uses GRB for WS2812B |
| Ring freezes after app/service restart | The firmware drops a short stream read and reconnects automatically; verify `streamClients=1` and `streamFrames` growing in `/health` |
| Ring stutters or flashes | First check `streamClients=1` and `streamFrames` ≈30/s; if the stream is stable, check the 5 V supply/ground, the 330 Ω data resistor and level shifter, and try a lower `currentLimitMa` |

## Enclosure

A printable V5 enclosure for the ring and the ESP32-C3 board lives in
[`hardware/enclosure/v5/`](../hardware/enclosure/v5/): two print-ready STLs, the
Blender source, preview renders and print/assembly notes. See
[hardware/README.md](../hardware/README.md) for the details.

## Safety

The LEDs draw about 60 mA each at full white (24 LEDs ≈ 1.44 A, 60 LEDs ≈ 3.6 A).
Use a dedicated 5 V supply sized for the chain, keep the ESP32 and LED grounds
common, and never power LEDs from the 3.3 V rail.
