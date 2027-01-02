# App Review: why `com.apple.security.network.server` stays

Status: 2026-11-28. App Review sent an automated “App Review Guideline Issue”
saying the build declares `com.apple.security.network.server` without matching
functionality. **This is a false positive.** The entitlement backs two shipping
features and cannot be removed without breaking the app, so the correct action
is the second one Apple offers: reply with the explanation and put it in the
App Review Information notes.

**No new build is needed.** Only the review notes change, so reply in the
Resolution Center, then resubmit the existing build for review.

## Where the entitlement is actually used

| Listener | Bind | Direction | Who connects | Code |
|---|---|---|---|---|
| Framed LED stream, TCP 7802 | all interfaces + Bonjour `_agentring._tcp` | inbound only | the paired ESP32-C3 ring reads frames at 3 bytes per LED (72 bytes on the default 24-LED ring) at ~30 fps | `macos/Sources/AgentRing/FrameStreamServer.swift` |
| Local HTTP API, TCP 7801 | `127.0.0.1` only | inbound only | the app's own UI (`/state`, `/health`, `/frame`) plus user-installed CLI hooks and local adapters (`POST /ingest`) | `macos/Sources/AgentRing/HTTPServer.swift`, `EmbeddedService.swift` |

The ring is the product's hardware half. The firmware (`firmware/esp32/agentring_ring/ring_client.cpp`)
resolves the Mac over mDNS and dials **it**; the Mac app never dials the ring.
That makes the inbound listener irreducible: the app must accept the
connection. The app serves no files, exposes no commands over the ring stream,
and binds the HTTP API to loopback so it is unreachable from the network.

## Copy-paste reply for the Resolution Center (English)

> Hello,
>
> Thank you for the review. AgentRing needs `com.apple.security.network.server`:
> the entitlement is not incidental and there is no separate server feature that
> could be dropped. The app is a controller for a companion ESP32-C3 LED ring,
> and it must accept two kinds of inbound connections.
>
> **1. The physical ring, over the local network (TCP 7802).** After the user
> pairs the ring on the same Wi-Fi, the ring discovers the Mac through Bonjour
> (`_agentring._tcp`) and opens a TCP connection to the app, then keeps reading
> the LED frame the app renders — 3 bytes per LED, 72 bytes on the default
> 24-LED ring (about 30 fps). The frame path is inbound only — the app does not dial the ring for
> frames — so only a listening socket makes this possible; without the
> entitlement the listener cannot be created and the ring stays dark. (The
> app→ring connections — optional firmware upload, geometry edit, identify and
> forget — go to the ring's HTTP port 8080; they are outbound and use the
> client entitlement.) This is the
> app's core function, not a background service.
>
> **2. Local automation clients on loopback (HTTP, 127.0.0.1:7801).** The app
> hosts an embedded HTTP service. Its own UI polls it — `GET /state`, `/health`
> and `/frame` drive the preview, the menu bar and the diagnostics, so the
> listener is active at all times, including in Demo mode. User-installed CLI
> hooks (Codex, Claude Code, DeepSeek Harness, WorkBuddy) and local adapters `POST
> /ingest` to report agent activity. The listener binds to 127.0.0.1 explicitly
> and rejects every non-loopback request.
>
> The submitted Info.plist declares NSLocalNetworkUsageDescription and
> NSBonjourServices (_agentring._tcp) for exactly this connection.
>
> The app also contains no serial-port code and declares no USB entitlement.
>
> Nothing is served to the internet. The only LAN-facing listener is the
> read-only frame stream: it writes frames (3 bytes per LED), accepts no commands and
> serves no files. Outbound traffic (the firmware manifest and image from
> https://ainx.ink) uses `com.apple.security.network.client`, which is also
> declared.
>
> The functionality is visible in the screenshots already supplied: the General
> page screenshot (`04-general.png`) shows the “Service running” header pill and
> the ring as connected, and the sidebar shows “Service connected”.
>
> To verify in the submitted build:
> 1. Open AgentRing, press ⌘, and go to General. The header pill shows “Service
>    running” and the sidebar shows “Service connected” for the built-in service
>    at 127.0.0.1:7801.
> 2. `curl http://127.0.0.1:7801/health` returns JSON with `ok`, `version`,
>    `sessions`, `port`, `pixels`, `shape`, frame counters, `streamClients` and
>    `rings`.
> 3. `lsof -nP -iTCP:7801 -sTCP:LISTEN` shows a listener on 127.0.0.1 only;
>    `lsof -nP -iTCP:7802 -sTCP:LISTEN` shows the ring stream.
> 4. `dns-sd -B _agentring._tcp` shows the Bonjour service the ring uses.
>
> If the entitlement is removed, both listeners fail to bind, General shows
> “Service offline” (header pill and sidebar), and neither the ring nor the hook
> integrations work. The entitlement is the minimum needed for the documented
> functionality.
>
> I have added this explanation to the App Review Information notes. I can send
> a short screen recording of the ring receiving frames, or a build with
> verbose logging, if that helps.
>
> Best regards,
> <YOUR_NAME>

## Verification run on this machine (2026-11-28)

The development build was running with a real ring on the LAN:

```
$ lsof -nP -iTCP:7801 -sTCP:LISTEN
AgentRing 84864 pengyu 6u IPv4 TCP 127.0.0.1:7801 (LISTEN)

$ lsof -nP -iTCP:7802 -sTCP:LISTEN
AgentRing 84864 pengyu 7u IPv6 TCP *:7802 (LISTEN)

$ curl -s http://127.0.0.1:7801/health
{"demo":false,"frames":350360,"ok":true,"port":7801,"sessions":4,
 "streamClients":1,"streamFrames":135715,
 "streamLastFrameFrom":"192.168.20.229","version":"0.9.0"}
```

`streamClients: 1` with a LAN address is the ring connected to the listener.
The sample was captured on 0.9.0; current builds also return `pixels`, `shape`,
`preview`, the `last*`/`lan*` timestamps, `hostId`, `hostName`, `pairing` and
`rings`. The App Store build runs the same embedded service; the sandbox is
what makes `network.server` mandatory for those binds. The checked-in
screenshots are also from 0.9.2; see [`README.md`](README.md) for the recapture
note.

## App Review Information → Notes

Paste `metadata/en-US/review_notes.txt` (it now opens with the entitlement
justification and the same verification steps). The Chinese listing has the
equivalent text in `metadata/zh-Hans/review_notes.txt` and
`listing/zh-Hans/listing.md`.

## If Apple insists anyway

Do not delete the entitlement — the ring cannot work without it. Escalate with
the recording and the reasoning above. The only code-level alternative would be
inverting the connection (the app dials the ring and the ring listens), which
requires a firmware redesign and a new hardware flash for existing owners; it is
not a reasonable consequence of an automated scan.

## Reply (Chinese, for reference)

> 您好，
>
> 感谢审核。AgentRing 确实需要 `com.apple.security.network.server`，这不是多余的声明，也不存在可以单独删掉的“服务器功能”。这个 App 是一枚 ESP32-C3 灯环的控制器，需要接受两类入站连接。
>
> 1. 灯环的局域网连接（TCP 7802）。用户把灯环配到同一 Wi-Fi 后，灯环通过 Bonjour（`_agentring._tcp`）发现这台 Mac，主动连接 App，并持续读取 App 渲染的灯环帧——每颗 3 字节，默认 24 颗时 72 字节（约 30 fps）。帧流是纯入站的——App 不会主动连接灯环取帧——只有监听套接字才能建立这条连接；没有该 entitlement 就无法创建监听，灯环不会亮。（App→灯环 连接——可选的固件上传、修改灯珠、识别和忘记——都发往灯环 HTTP 8080，属于出站，使用 client entitlement。）这是 App 的核心功能。
> 2. loopback 上的本地自动化客户端（HTTP，127.0.0.1:7801）。App 内嵌一个 HTTP 服务，自己的界面轮询它（`GET /state`、`/health`、`/frame` 驱动预览、菜单栏与诊断），因此即使在演示模式下监听也一直工作；用户自行安装的 Codex、Claude Code、DeepSeek Harness、WorkBuddy hooks 与本地适配器通过 `POST /ingest` 上报状态。监听显式绑定 127.0.0.1，并拒绝所有非 loopback 请求。
>
> 提交的 Info.plist 也已声明 NSLocalNetworkUsageDescription 与 NSBonjourServices（_agentring._tcp），正是为这条连接服务。
>
> App 同样不含串口代码，也没有声明 USB entitlement。
>
> App 不向互联网提供任何内容。唯一对局域网开放的监听是只读帧流：只写帧（每颗 3 字节），不接受命令、不提供文件。对外请求（从 https://ainx.ink 下载固件清单与镜像）使用同样已声明的 `com.apple.security.network.client`。
>
> 已提交的截图中也能看到该功能：通用页截图（`04-general.png`）显示页头「服务运行中」与已连接的灯环，侧栏显示「本地服务已连接」。
>
> 在提交的构建中验证：
> 1. 打开 AgentRing，按 ⌘, 进入通用页，页头显示「服务运行中」、侧栏显示「本地服务已连接」，对应内置服务监听 127.0.0.1:7801。
> 2. `curl http://127.0.0.1:7801/health` 返回含 `ok`、`version`、`sessions`、`port`、`pixels`、`shape`、帧计数、`streamClients` 与 `rings` 的 JSON。
> 3. `lsof -nP -iTCP:7801 -sTCP:LISTEN` 只监听 127.0.0.1；`lsof -nP -iTCP:7802 -sTCP:LISTEN` 为灯环帧流。
> 4. `dns-sd -B _agentring._tcp` 可看到灯环用来发现 App 的 Bonjour 服务。
>
> 移除该 entitlement 后两个监听都无法建立，通用页页头显示「服务未运行」，灯环与 hooks 接入均不可用。该 entitlement 是文档功能所需的最小集合。相关说明已补充到 App Review Information 备注中；如有需要，我可以提供灯环接收帧的录屏或带详细日志的构建。
>
> 谢谢。
