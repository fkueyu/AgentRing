# Documentation

[中文](README.zh.md) · [English](README.md)

| Document | What it covers |
|---|---|
| [Installation](installation.md) | Requirements, app/embedded service/firmware deployment, agent hookup, upgrade, uninstall and troubleshooting |
| [Usage](usage.md) | Menu bar, the four pages, states and colours, previews, sources, shortcuts and FAQ |
| [Ring pairing](pairing.md) | Ring/Mac identity, mDNS TXT, handshake, pairing/unpair, multiple rings and the acceptance matrix |
| [Architecture](architecture.md) | Components, data flow, state machine, rendering, embedded service, plugin and app design |
| [Configuration](configuration.md) | `config.json` (under `~/.agentring/` or `~/Library/Application Support/AgentRing/`), palettes, effects, source detection, HTTP API |
| [Hardware](hardware.md) | ESP32-C3 wiring, power, provisioning, flashing, troubleshooting |
| [Development](development.md) | Local setup, tests, build, plugin reload and the source-only release checklist |
| [Decisions](decisions.md) | Why polling, the raw TCP frame stream, loopback-only APIs, one palette vocabulary, manifest-based agent detection, effect previews and ring pairing |

Screenshots use the Chinese interface; switch the app to English in **General → Language** if you prefer English labels.

Start with the root [README](../README.en.md) for the quick start, then follow
[Installation](installation.md) for a full deployment and [Usage](usage.md) for
the day-to-day interface.
