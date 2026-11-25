# AgentRing — App Store Connect（简体中文）

## App 信息

| 字段 | 填写内容 |
|---|---|
| 名称 | AgentRing：AI 状态灯环 |
| 副标题 | 菜单栏里的 AI agent 状态灯 |
| Bundle ID | ink.ainx.AgentRing |
| SKU | agentring-macos-001 |
| 主语言 | 简体中文 |
| 分类 | 开发者工具 |
| 次要分类 | 工具 |
| 内容版权 | AgentRing 为原创软件；Codex、Claude、DeepSeek Harness 等产品名称归各自所有者，仅用于说明接入。 |
| 年龄分级 | 4+ |
| 价格 | 免费 |
| 版权 | 2026 AINX |
| 支持 URL | https://ainx.ink/agentring/support/ |
| 营销 URL | https://ainx.ink/agentring/ |
| 隐私 URL | https://ainx.ink/agentring/privacy/ |

App Store 的 Name 按完整字符串查重。如果 **AgentRing：AI 状态灯环** 也被占用，改用 **AgentHalo：AI 状态灯环**，Bundle ID、副标题和截图保持不变。

## 促销文本

给 Mac 上运行的 AI agent 一个安静、原生的状态灯。

## 描述

AgentRing 把 Mac 上 AI agent 的实时活动，变成一圈 24 颗 LED 的状态灯，以及一个克制、原生的菜单栏 App。

它支持 Codex、DeepSeek Harness 和 Claude Code。等待审批、报错、改文件、执行工具、等模型回复、完成和空闲各有不同的颜色和动效，抬头看一眼灯环就知道谁需要处理，不用来回切窗口。

功能

• 实时状态灯环——一眼看到哪个 agent 需要关注。
• 一帧到底——App 预览和物理灯环收到同一份 72 字节帧。
• 灯光工作室——亮度、gamma、功耗保护、夜间模式、待机、布局和每状态动效，全部带实时预览。
• 演示模式——没有 agent 或灯环时，用 3 个合成会话展示完整界面。
• 本地优先——无账号、无云、无统计、无广告。
• 固件更新——兼容的 ESP32-C3 灯环可通过 Wi-Fi 更新，更新前校验镜像。
• 中英双语——随时在中英文之间切换。

硬件

AgentRing 为开源 ESP32-C3 + 24 颗 WS2812B 灯环设计。硬件不是 App 内购买项；没有硬件也可以用演示模式体验。Agent 接入和物理灯环都在 App Store 沙盒之外配置，App 内提供接入指南链接。

隐私

会话元数据留在你的 Mac 上。本地 HTTP API 只绑定 loopback；只有只读的帧流会在局域网开放给灯环。没有账号、云同步、统计或广告。

需要 macOS 14 或更高。AgentRing 是菜单栏工具，没有 Dock 图标。

## 关键词

AI agent,状态灯,菜单栏,LED 灯环,ESP32,开发者工具,Codex,Claude,DeepSeek,固件

## 0.9.0 新内容

AgentRing 0.9.0 带来自包含本地服务、演示模式、带校验的 ESP32-C3 灯环 Wi-Fi 固件更新，以及更精致的中英双语界面。

## 审核备注

AgentRing 是一个用于可选开源 ESP32-C3 LED 灯环的菜单栏 App。不需要账号、登录、购买或云账户。

没有硬件时查看完整界面：
1. 从菜单栏打开 AgentRing，按 ⌘, 打开设置。
2. 进入 通用 → 维护。
3. 开启演示模式。预览页会出现 3 个合成会话，灯光页显示实时灯环预览，菜单栏同步更新。

App 会在本机启动仅 loopback 的服务（127.0.0.1:7801/7802），并广播 _agentring._tcp 供灯环发现。所有 HTTP 路由只接受 loopback；只读 TCP 帧流仅在局域网开放。

App Store 版只通过 Wi-Fi OTA 更新兼容灯环固件，不访问 USB。直发版/恢复工具另有 USB 刷写，但不会提交到 App Store。

Codex、DeepSeek Harness、Claude Code 的接入由用户在 App Store 沙盒之外安装。来源页只提供接入指南链接，不修改这些工具的配置文件。App 不收集用户数据。

## App 隐私

- 收集数据：**无**
- 跟踪：**否**
- 第三方广告：**否**
- 统计：**否**
- 需要账号：**否**

## 出口合规

App 只使用 Apple 系统/HTTPS 网络和 SHA-256 完整性校验，不实现自定义加密。请按你的实际分发情况确认出口合规答案。

## 审核联系人

- 姓名：`<YOUR_NAME>`
- 邮箱：`<YOUR_EMAIL>`
- 电话：`<YOUR_PHONE>`

## 截图

从 `macos/AppStore/screenshots/zh-Hans/` 上传：

1. `01-preview.png`
2. `02-lighting.png`
3. `04-general.png`
