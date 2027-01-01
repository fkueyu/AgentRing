#!/usr/bin/env node
// Merge AgentRing into WorkBuddy's settings.json without touching other hooks.
//
// WorkBuddy desktop stores its settings in ~/.workbuddy/settings.json
// (CODEBUDDY_CONFIG_DIR / WORKBUDDY_CONFIG_DIR point there), while CodeBuddy
// IDE uses ~/.codebuddy/settings.json. Both are updated so hooks fire in either
// host. WorkBuddy uses the same Claude Code-style hook payload
// (`session_id`, `cwd`, `hook_event_name`, `tool_name`) and hook config shape,
// so the shared shim only needs a different source name.
//
//   node scripts/install-workbuddy-hooks.mjs            # add entries (idempotent)
//   node scripts/install-workbuddy-hooks.mjs --uninstall
//   node scripts/install-workbuddy-hooks.mjs --dry-run
//
// A timestamped backup is written next to each settings.json before changing it.

import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const SOURCE_SHIM = path.join(HERE, 'agentring-hook.sh')
// Hook commands run through a shell, so the installed path must not contain
// spaces (the repository may live under one). Match the Codex/Claude installers
// and point every hook at the stable copy.
const SHIM_DIR = path.join(os.homedir(), '.agentring')
const SHIM = path.join(SHIM_DIR, 'hook.sh')
const MARKER = '.agentring/hook.sh'

// WorkBuddy supports these events; each maps to a known AgentRing state in
// HookMapper.map. PreCompact/SubagentStop are intentionally omitted because
// they do not map to a ring state.
const EVENTS = [
  'SessionStart',
  'UserPromptSubmit',
  'PreToolUse',
  'PostToolUse',
  'Notification',
  'Stop',
  'SessionEnd',
]

const args = process.argv.slice(2)
const uninstall = args.includes('--uninstall')
const dryRun = args.includes('--dry-run')
const settingsPaths = process.env.CODEBUDDY_SETTINGS
  ? [process.env.CODEBUDDY_SETTINGS]
  : [
      path.join(os.homedir(), '.workbuddy', 'settings.json'),
      path.join(os.homedir(), '.codebuddy', 'settings.json'),
    ]

function log(m) {
  console.log(`[agentring:workbuddy] ${m}`)
}

function isOurs(hook) {
  const command = String(hook?.command || '')
  return command.includes(MARKER) && /--source[= ]workbuddy\b/.test(command)
}

function processFile(settingsPath) {
  let doc = {}
  if (fs.existsSync(settingsPath)) {
    doc = JSON.parse(fs.readFileSync(settingsPath, 'utf8'))
  }
  doc.hooks ||= {}

  const before = JSON.stringify(doc)

  if (uninstall) {
    for (const event of Object.keys(doc.hooks)) {
      const groups = doc.hooks[event]
      if (!Array.isArray(groups)) continue
      doc.hooks[event] = groups
        .map((group) => ({
          ...group,
          hooks: (group.hooks || []).filter((hook) => !isOurs(hook)),
        }))
        .filter((group) => (group.hooks || []).length > 0)
      if (doc.hooks[event].length === 0) delete doc.hooks[event]
    }
  } else {
    for (const event of EVENTS) {
      const groups = doc.hooks[event] || (doc.hooks[event] = [])
      const exists = groups.some((group) => (group.hooks || []).some(isOurs))
      if (exists) continue
      groups.push({
        matcher: '',
        hooks: [{ type: 'command', command: `'${SHIM}' --source workbuddy`, timeout: 5 }],
      })
    }
    // Keep the file's key order stable and readable, like the other installers.
    doc.hooks = Object.fromEntries(
      Object.entries(doc.hooks).sort(([a], [b]) => a.localeCompare(b)),
    )
  }

  const after = JSON.stringify(doc)
  if (before === after) {
    log(`already up to date: ${settingsPath}`)
    return
  }

  if (dryRun) {
    log(`dry run — would write ${settingsPath}:`)
    console.log(JSON.stringify(doc, null, 2))
    return
  }

  fs.mkdirSync(path.dirname(settingsPath), { recursive: true })
  if (fs.existsSync(settingsPath)) {
    const stamp = new Date().toISOString().replace(/[:.]/g, '-')
    const backup = `${settingsPath}.agentring-${stamp}`
    fs.copyFileSync(settingsPath, backup)
    log(`backup: ${backup}`)
  }

  fs.writeFileSync(settingsPath, JSON.stringify(doc, null, 2) + '\n')
  log(`${uninstall ? 'removed from' : 'installed into'} ${settingsPath}`)
}

if (!uninstall && !dryRun) {
  fs.mkdirSync(SHIM_DIR, { recursive: true })
  fs.copyFileSync(SOURCE_SHIM, SHIM)
  fs.chmodSync(SHIM, 0o755)
}

for (const settingsPath of settingsPaths) {
  processFile(settingsPath)
}
if (!uninstall) {
  log('WorkBuddy may ask you to trust the new hooks once; other hooks are untouched')
}
