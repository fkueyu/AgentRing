# AgentRingCore

[中文](README.zh.md) · [English](README.md)

Swift port of AgentRing's state, config and frame models, shared by the App Store
app. The current slices are the per-session state machine, the v3 `RingConfig`
and the frame renderer (layout, accent palettes, per-state effects, standby,
gamma/night mode and the power budget); the HTTP/TCP server and demo clock
follow.

```sh
swift test --package-path macos/AgentRingCore
```

The store accepts the same unified event vocabulary as the original implementation
(`session-start`, `turn-start`, `tool-start`, `tool-end`, `waiting`, `turn-end`,
`error`, `session-end`, `control`) and implements the original implementation's done hold, stale
fallback, idle TTL, session-end grace and out-of-order guards. `RingConfig`
mirrors the original implementation's v3 ranges, defaults and colour/effect/source fallbacks.

`FrameRenderer.render` produces the same 72-byte RGB frame the original implementation serves on
`/frame`. There are 29 XCTest cases (`swift test`).
