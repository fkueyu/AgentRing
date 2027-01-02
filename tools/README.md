# Tools

[中文](README.zh.md) · [English](README.md)

Small local debugging helpers; not part of the service runtime.

| Tool | Purpose |
|---|---|
| `ring-ascii.mjs` | Prints the current frame as ANSI blocks plus a session table (`--watch`, `--port`, or `AGENTRING_PORT`); adapts to the ring's reported LED count |
| `render-ring.py` | Fetches `/frame` (or `--url` / `--state`) and renders a PNG for documentation or comparison (`--out`, `--title`) |
