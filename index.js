/**
 * dsh-win-topmost —— host half.
 *
 * Pins the DSH NEXT main window above every other window by spawning a small
 * PowerShell guard (lib/topmost-guard.ps1). The guard:
 *
 *   - finds the DSH window by process image name + largest visible area,
 *   - sets WS_EX_TOPMOST with SetWindowPos(SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE),
 *     so the window is never focused, resized, moved or activated,
 *   - re-applies the pin whenever something resets it,
 *   - exits on its own once the DSH window is gone.
 *
 * Nothing here touches app.asar. The plugin only drives user32 through an
 * ordinary user-level process, so it keeps working across DSH upgrades.
 */
import { spawn } from 'node:child_process'
import { existsSync, mkdirSync, appendFileSync, readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const GUARD = join(HERE, 'lib', 'topmost-guard.ps1')

const DEFAULTS = {
  enabled: true,
  intervalSec: 15,
  forceRaise: false,
  exeName: 'DSH NEXT.exe'
}

function stateDir() {
  const home = process.env.DSH_HOME || join(homedir(), '.dsh')
  return join(home, 'win-topmost')
}

/** User overrides live in a plain JSON file so they survive plugin updates. */
function readFileConfig() {
  try {
    const p = join(stateDir(), 'config.json')
    if (!existsSync(p)) return {}
    return JSON.parse(readFileSync(p, 'utf8')) ?? {}
  } catch {
    return {}
  }
}

function resolveConfig(config) {
  const merged = { ...DEFAULTS, ...(config ?? {}), ...readFileConfig() }
  const interval = Number(merged.intervalSec)
  return {
    enabled: merged.enabled !== false,
    intervalSec: Number.isFinite(interval) && interval >= 2 ? Math.round(interval) : DEFAULTS.intervalSec,
    forceRaise: merged.forceRaise === true,
    exeName: typeof merged.exeName === 'string' && merged.exeName.trim() ? merged.exeName.trim() : DEFAULTS.exeName
  }
}

function findPowerShell() {
  const root = process.env.SystemRoot || 'C:\\Windows'
  const candidates = [
    join(root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
    'powershell.exe',
    'pwsh.exe'
  ]
  for (const candidate of candidates) {
    if (candidate.includes('\\') && !existsSync(candidate)) continue
    return candidate
  }
  return 'powershell.exe'
}

function log(line) {
  try {
    const dir = stateDir()
    mkdirSync(dir, { recursive: true })
    appendFileSync(join(dir, 'guard.log'), `[${new Date().toISOString()}] ${line}\n`)
  } catch {
    /* logging must never break the guard */
  }
}

export function apply(ctx, config) {
  const cfg = resolveConfig(config)

  if (process.platform !== 'win32') {
    log('skipped: not win32')
    return
  }
  if (!cfg.enabled) {
    log('skipped: disabled by config')
    return
  }
  if (!existsSync(GUARD)) {
    log(`skipped: guard script missing at ${GUARD}`)
    return
  }

  const start = () => {
    const args = [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy', 'Bypass',
      '-WindowStyle', 'Hidden',
      '-File', GUARD,
      '-ExeName', cfg.exeName,
      '-IntervalSec', String(cfg.intervalSec),
      '-ForceRaise', cfg.forceRaise ? '1' : '0',
      '-LogPath', join(stateDir(), 'guard.log')
    ]

    const child = spawn(findPowerShell(), args, {
      detached: false,
      windowsHide: true,
      stdio: 'ignore'
    })

    child.on('error', error => log(`spawn failed: ${error.message}`))
    child.on('exit', (code, signal) => log(`guard exited code=${code} signal=${signal}`))
    log(`guard started pid=${child.pid} interval=${cfg.intervalSec}s forceRaise=${cfg.forceRaise} exe=${cfg.exeName}`)

    return () => {
      log('guard stopping')
      try { child.kill() } catch { /* already gone */ }
    }
  }

  if (typeof ctx?.effect === 'function') {
    ctx.effect(start)
  } else {
    const stop = start()
    if (typeof ctx?.on === 'function') ctx.on('dispose', stop)
  }
}