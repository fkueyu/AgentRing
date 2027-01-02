# 工具

[中文](README.zh.md) · [English](README.md)

本地小调试工具，不属于 service 运行时。

| 工具 | 用途 |
|---|---|
| `ring-ascii.mjs` | 以 ANSI 色块打印当前帧并附会话表（`--watch`、`--port` 或 `AGENTRING_PORT`），按灯环上报的灯珠数自适应 |
| `render-ring.py` | 拉取 `/frame`（或 `--url` / `--state`）并渲染 PNG，用于文档或对比（`--out`、`--title`） |
