# AgentRingCore

[中文](README.zh.md) · [English](README.md)

Shared Swift package used by the AgentRing app (both the SPM build and the Xcode
project). It holds the pure logic: the per-session state machine, the v3
`RingConfig`, the per-geometry frame renderer (layout, accent palettes,
per-state effects, standby, gamma/night mode and the power budget), device
geometry, the pairing line/store/hello parsers, firmware manifest and version
helpers, and the demo director. The HTTP/TCP server lives in the app target.

```sh
swift test --package-path macos/AgentRingCore
```

The store accepts the unified event vocabulary (`session-start`, `turn-start`,
`thinking`, `tool-start`, `tool-end`, `waiting`, `turn-end`, `error`,
`session-end`, `control`) and implements the done hold, stale fallback, idle
TTL, session-end grace and out-of-order guards. `RingConfig` owns the v3 ranges,
defaults and colour/effect/source fallbacks.

`FrameRenderer.render` produces the `pixels × 3`-byte RGB frame the service
serves on `/frame` and the TCP stream (72 bytes on the default 24-LED ring).
There are 60 XCTest cases (`swift test`).
