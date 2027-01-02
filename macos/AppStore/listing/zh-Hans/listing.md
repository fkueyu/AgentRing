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
| 内容版权 | AgentRing 为原创软件；Codex、Claude、DeepSeek Harness、WorkBuddy 等产品名称归各自所有者，仅用于说明接入。 |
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

AgentRing 把 Mac 上 AI agent 的实时活动，变成一圈 WS2812B LED 状态灯（默认 24 颗，可在 1–300 之间调整），以及一个克制、原生的菜单栏 App。

它支持 Codex、Claude Code、DeepSeek Harness 和 WorkBuddy。等待审批、报错、改文件、执行工具、等模型回复、完成和空闲各有不同的颜色和动效，抬头看一眼灯环就知道谁需要处理，不用来回切窗口。

功能

• 实时状态灯环——一眼看到哪个 agent 需要关注。
• 一帧到底——App 预览和物理灯环收到同一份帧，每颗灯 3 字节（默认 24 颗时为 72 字节）。
• 灯光工作室——亮度、gamma、功耗保护、夜间模式、待机、布局和每状态动效，全部带实时预览。
• 演示模式——没有 agent 或灯环时，用 3 个合成会话展示完整界面。
• 本地优先——无账号、无云、无统计、无广告。
• 固件更新——兼容的 ESP32-C3 灯环可检查官网新镜像并通过 Wi-Fi 更新，带 SHA-256 校验和字节级进度。
• 中英双语——随时在中英文之间切换。

硬件

AgentRing 为开源 ESP32-C3 驱动 WS2812B 灯环或灯带设计（默认 24 颗，1–300 可调）。硬件不是 App 内购买项；没有硬件也可以用演示模式体验。Agent 接入和物理灯环都在 App Store 沙盒之外配置，App 内提供接入指南链接。

隐私

会话元数据留在你的 Mac 上。本地 HTTP API 只绑定 loopback；只有只读的帧流会在局域网开放给灯环。没有账号、云同步、统计或广告。

需要 macOS 14 或更高。AgentRing 是菜单栏工具，没有 Dock 图标。

## 关键词

AI agent,状态灯,菜单栏,LED 灯环,ESP32,开发者工具,Codex,Claude,DeepSeek,固件

## 0.10.5 新内容

AgentRing 0.10.5 在通用页新增独立的固件更新区：先对比官网版本与灯环固件，再通过 Wi-Fi 更新，下载、SHA-256 校验、写入和重启全程显示字节级进度；只有灯环回报的版本与发布版本一致才算更新完成。WorkBuddy 成为与 Codex、Claude Code、DeepSeek Harness 并列的一等来源；菜单栏图标改回原生图标，尺寸与其他菜单栏项目一致；App 日志写入 ~/Library/Logs/AgentRing.log。配对与重连也更稳：同一批次的灯环不再撞 id，换了 id 回来的灯环保留原名，未知配对会自动解除，灯环先试缓存的 Mac 地址并按 1 s → 2 s → 4 s → 5 s 退避，连续失败两分钟才回退到配网门户。固件 0.10.0 及以上的灯环需要配对；更旧的固件仍可免配收帧。

## 审核备注

AgentRing 是一个用于可选开源 ESP32-C3 LED 灯环的菜单栏 App。不需要账号、登录、购买或云账户。

没有硬件时查看完整界面：
1. 从菜单栏打开 AgentRing，按 ⌘, 打开设置。
2. 进入 通用 → 偏好。
3. 开启演示模式。预览页会出现 3 个合成会话，灯光页显示实时灯环预览，菜单栏同步更新。

App Sandbox entitlement 说明：com.apple.security.network.server 是必需且正在使用的。
• 接收灯环的 TCP 7802 连接。ESP32-C3 灯环是本 App 驱动的硬件，配网后通过 Bonjour（_agentring._tcp）找到这台 Mac，主动连接 App，并持续读取 App 渲染的灯环帧——默认 24 颗时 72 字节，每颗 3 字节，最多 300 颗（约 30 fps）。帧流是纯入站的——App 不会主动连接灯环取帧——因此必须有 server entitlement 才能建立监听；没有它灯环收不到任何帧。（App→灯环 的连接只有可选的固件上传、修改灯珠、识别和忘记，都发往灯环 HTTP 8080，属于出站，使用 network.client。）
• 接收 127.0.0.1:7801 的 HTTP 连接。内嵌服务由 App 自己的界面轮询（GET /state、/health、/frame 驱动预览、菜单栏与诊断），也由用户自行安装的 CLI hooks 与本地适配器 POST /ingest 上报 agent 状态。监听显式绑定 127.0.0.1，并拒绝任何非 loopback 请求。
提交的 Info.plist 也已声明 NSLocalNetworkUsageDescription 与 NSBonjourServices（_agentring._tcp），正是为这条连接服务。

App 不向互联网提供任何内容。唯一对局域网开放的监听是只读帧流：只写帧，不接受命令，不提供文件。对外请求（从 https://ainx.ink 下载固件清单与镜像）使用同样已声明的 com.apple.security.network.client。

在提交的构建中验证：
1. 打开 AgentRing，按 ⌘, 进入 通用。页头显示「服务运行中」，对应的内置服务监听 127.0.0.1:7801。
2. 终端执行：curl http://127.0.0.1:7801/health
3. lsof -nP -iTCP:7801 -sTCP:LISTEN（仅绑定 127.0.0.1）与 lsof -nP -iTCP:7802 -sTCP:LISTEN（灯环帧流）
4. dns-sd -B _agentring._tcp 可看到灯环用来发现 App 的 Bonjour 服务。

若移除该 entitlement，两个监听都无法建立，通用页页头会显示「服务未运行」，实体灯环与 hooks 接入均不可用。不存在可以单独删掉的“服务器功能”。

App 不包含任何串口/USB 刷写代码，也没有声明 USB entitlement。固件更新只走 Wi-Fi OTA；空白板与救砖由官网网页刷写器（https://ainx.ink/agentring/flash/）处理。

Codex、Claude Code、DeepSeek Harness、WorkBuddy 的接入由用户在 App Store 沙盒之外安装。来源页只提供接入指南链接，不修改这些工具的配置文件。App 不收集用户数据。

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
