# Scripts

[中文](README.zh.md) · [English](README.md)

Optional user-level helpers. All scripts are idempotent and safe to re-run after
moving the checkout. The AgentRing runtime does not need Node.

| Script | What it does |
|---|---|
| `agentring-hook.sh` | Shared hook shim: reads a Codex/Claude/WorkBuddy hook payload from stdin and posts it to `127.0.0.1:7801/ingest?source=…` (override the port with `AGENTRING_PORT`); writes `hook.log` next to itself (rotated at 256 KB) and always exits 0 |
| `install-codex-hooks.mjs` | Merges the 7 Codex hook events into `~/.codex/hooks.json`, copies the shim to `~/.agentring/hook.sh` (backs up first; `--uninstall`/`--dry-run`) |
| `install-claude-hooks.mjs` | Merges the Claude hook events (including `StopFailure`) into `~/.claude/settings.json`, preserving other hooks (backs up first; `--uninstall`/`--dry-run`) |
| `install-workbuddy-hooks.mjs` | Merges the WorkBuddy (CodeBuddy) hook events into `~/.workbuddy/settings.json` and `~/.codebuddy/settings.json`, preserving other hooks (backs up first; `--uninstall`/`--dry-run`) |
| `install-app.mjs` | Optional: writes `ink.ainx.AgentRing.plist` for `/Applications/AgentRing.app`; a clean quit stays quit, a crash is relaunched |
| `sync-version.mjs` | Keeps package versions in sync with the root `VERSION` file (`--check` for CI) |
| `build-firmware.mjs` | Compiles the ring firmware and publishes the app/merged USB images plus a SHA-256 manifest under the website `public/agentring/firmware/` |
| `pairing_e2e.py` | End-to-end pairing test with a fake ring on ports 1801/1802 (`--keep-data`, `--verbose`) |

The hook installers are also available from npm:

```sh
npm run install:codex      # or uninstall:codex
npm run install:claude     # or uninstall:claude
npm run install:workbuddy  # or uninstall:workbuddy
```

`install-app.mjs` expects the app at `/Applications/AgentRing.app` (override with
`AGENTRING_APP`); run `./macos/build.sh` and copy the bundle there first. It
accepts `--uninstall`.

The embedded service does not run installers from inside the app sandbox. The
Sources page reports what it detects; install hooks with the commands above.
