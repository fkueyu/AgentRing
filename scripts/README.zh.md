# 脚本

[中文](README.zh.md) · [English](README.md)

可选的用户级辅助脚本。全部可重复执行，移动 checkout 后仍然可用。AgentRing 运行时
不需要 Node。

| 脚本 | 作用 |
|---|---|
| `agentring-hook.sh` | 共享 hook shim：从 stdin 读 Codex/Claude/WorkBuddy hook 负载并 POST 到 `127.0.0.1:7801/ingest?source=…`（端口可用 `AGENTRING_PORT` 覆盖）；日志写在自身同目录的 `hook.log`（超过 256 KB 轮转），始终退出 0 |
| `install-codex-hooks.mjs` | 把 7 个 Codex hook 事件合并到 `~/.codex/hooks.json`，把 shim 复制到 `~/.agentring/hook.sh`（先备份；支持 `--uninstall`/`--dry-run`） |
| `install-claude-hooks.mjs` | 把 Claude hook 事件（含 `StopFailure`）合并到 `~/.claude/settings.json`，保留其他 hooks（先备份；支持 `--uninstall`/`--dry-run`） |
| `install-workbuddy-hooks.mjs` | 把 WorkBuddy（CodeBuddy）hook 事件合并到 `~/.workbuddy/settings.json` 和 `~/.codebuddy/settings.json`，保留其他 hooks（先备份；支持 `--uninstall`/`--dry-run`） |
| `install-app.mjs` | 可选：为 `/Applications/AgentRing.app` 写 `ink.ainx.AgentRing.plist`；正常退出不重启，崩溃后重启 |
| `sync-version.mjs` | 让各 package 版本与根目录 `VERSION` 保持一致（CI 用 `--check`） |
| `build-firmware.mjs` | 编译灯环固件，把 app/merged USB 镜像和 SHA-256 manifest 发布到官网 `public/agentring/firmware/` |
| `pairing_e2e.py` | 用假灯环跑端到端配对测试，默认端口 1801/1802（`--keep-data`、`--verbose`） |

hook 安装器也可从 npm 调用：

```sh
npm run install:codex      # 或 uninstall:codex
npm run install:claude     # 或 uninstall:claude
npm run install:workbuddy  # 或 uninstall:workbuddy
```

`install-app.mjs` 期望 App 在 `/Applications/AgentRing.app`（可用 `AGENTRING_APP`
覆盖）；先运行 `./macos/build.sh` 并复制过去。支持 `--uninstall`。

内嵌服务不会在 App 沙盒里执行安装器。来源页只报告检测结果；hooks 用上面的命令安装。
