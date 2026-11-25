# AgentRingCore

[中文](README.zh.md) · [English](README.md)

AgentRing 状态、配置与帧渲染的 Swift 版本，供 App Store 版 App 共用。当前已完成每个
会话的状态机、v3 `RingConfig` 和 frame 渲染（布局、会话配色、每状态动效、待机、
gamma/夜间模式和功耗预算）；HTTP/TCP 服务和演示时钟随后补上。

```sh
swift test --package-path macos/AgentRingCore
```

状态机接受与 service 相同的事件词汇（`session-start`、`turn-start`、`tool-start`、
`tool-end`、`waiting`、`turn-end`、`error`、`session-end`、`control`），并实现完成停留、
静默降级、空闲 TTL、session-end 宽限和乱序保护。`RingConfig` 对齐 service 的 v3 范围、
默认值，以及颜色/动效/来源的回退规则。`FrameRenderer.render` 输出与 service `/frame`
相同的 72 字节 RGB 帧。共 29 个 XCTest 用例（`swift test`）。
