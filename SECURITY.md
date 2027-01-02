# Security policy

[中文](SECURITY.zh.md) · [English](SECURITY.md)

## Supported versions

| Version | Supported |
|---|---|
| 0.10.x | Yes |
| 0.9.x | No |
| 0.4.x | No |
| 0.2.x | No |
| 0.1.x | No |

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use the repository's
private security advisory form, or contact the maintainers through the address
listed on the repository profile. Include the affected component (service, app,
DSH plugin or firmware), a minimal reproduction and the impact.

## Threat model

AgentRing is a local-first tool, not an internet service.

- The embedded service binds HTTP to `127.0.0.1:7801` (loopback only) and the
  read-only raw frame stream to `0.0.0.0:7802` for the ESP32. All HTTP routes,
  including `/state`, `/config`, `/sources` and preview mutations, are
  loopback-only. There is no authentication and no TLS.
- `/sources` exposes local install paths and profile names to loopback clients.
  `POST /sources/<id>/install` returns `501` in this build; hooks are installed
  from the repository with `scripts/install-*-hooks.mjs`, which merge only
  AgentRing's own entries and write a timestamped backup.
- `POST /preview` / `DELETE /preview` temporarily override what the ring shows.
  Any local process can call them, and the override expires after its TTL at the
  latest.
- Do not expose ports `7801`/`7802` to the public internet or to an untrusted
  network. If you need remote access, put them behind a VPN/reverse proxy with
  authentication and TLS.
- The firmware provisioning AP is open by default and only exists while the
  device has no working Wi-Fi configuration. Set `AP_PASSWORD` in
  `firmware/esp32/agentring_ring/config.h` if you want a protected setup AP.
- The LAN protocol is not encrypted. Ring pairing only prevents mis-pairing and
  cross-talk, not an active attacker on the same network. Ring HTTP calls
  (OTA, geometry, identify, unpair) use one shared `X-AgentRing-Token` constant
  compiled into the firmware and the app; it is not a secret from anyone who can
  read this repository.
- Pairing secrets are stored in plaintext in `rings.json` (user-only file
  permissions) under `~/.agentring/` or
  `~/Library/Application Support/AgentRing/`. Anyone who can read that file or
  copy it to another Mac can impersonate this Mac to its rings.
- Wi-Fi credentials are stored in the ESP32 NVS in plaintext, as is normal for
  Arduino/ESP-IDF provisioning. Anyone with physical access to the board can
  read or replace them.
- The DSH plugin only sends lifecycle metadata (source, session id, cwd, tool
  name and state) to `127.0.0.1`. It does not send prompts, file contents or
  model output.
