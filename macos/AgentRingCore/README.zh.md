# AgentRingCore

[中文](README.zh.md) · [English](README.md)

AgentRing App（SPM 构建与 Xcode 工程共用）的 Swift 包，只放纯逻辑：每会话状态机、
v3 `RingConfig`、按几何渲染的 frame 渲染器（布局、会话配色、每状态动效、待机、
gamma/夜间模式和功耗预算）、设备几何、配对行/存储/hello 解析、固件清单与版本辅助，
以及演示导演。HTTP/TCP 服务在 App target 里。

```sh
swift test --package-path macos/AgentRingCore
```

状态机接受统一事件词汇（`session-start`、`turn-start`、`thinking`、`tool-start`、
`tool-end`、`waiting`、`turn-end`、`error`、`session-end`、`control`），并实现完成
停留、静默降级、空闲 TTL、session-end 宽限和乱序保护。`RingConfig` 负责 v3 范围、
默认值，以及颜色/动效/来源的回退规则。`FrameRenderer.render` 输出服务在 `/frame` 和
TCP 流上发送的 `颗数 × 3` 字节 RGB 帧（默认 24 颗灯环为 72 字节）。共 60 个 XCTest
用例（`swift test`）。
