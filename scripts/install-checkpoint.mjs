import { copyFileSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { loadConfig } from '../src/config.mjs'
import { discoverWorkspaces, HOOK_SCRIPTS } from '../src/layers/hooks.mjs'
import { ruleTargets } from '../src/layers/rules.mjs'
import { statePath } from '../src/purge/state.mjs'
import { expand } from '../src/util/fs.mjs'

const cfg = loadConfig()
const [action, checkpoint] = process.argv.slice(2)
const root = resolve(cfg.stateDir)

function capture(dir) {
  const workspaces = discoverWorkspaces(cfg)
  const hooks = [...(cfg.hooks.globalRoots || []).map(expand), ...workspaces.map((p) => join(p, '.agents'))]
  const paths = new Set([
    cfg.binaryPath, cfg.asarPath, ...ruleTargets(cfg, workspaces).map((item) => item.path),
    ...hooks.map((p) => join(p, 'hooks.json')),
    ...HOOK_SCRIPTS.map((name) => join(cfg.stateDir, 'hooks', name)),
    ...['applied.json', 'version-history.json'].map((name) => statePath(cfg, name)),
  ].map((p) => resolve(p)))
  const entries = []
  for (const path of paths) {
    const stat = lstatSync(path, { throwIfNoEntry: false })
    if (stat && !stat.isFile()) throw new Error('Expected a regular install target: ' + path)
    const file = stat ? String(entries.length) : null
    if (file !== null) copyFileSync(path, join(dir, file))
    entries.push({ path, file })
  }
  writeFileSync(join(dir, 'manifest.json'), JSON.stringify(entries))
}

function restore(dir) {
  const entries = JSON.parse(readFileSync(join(dir, 'manifest.json'), 'utf8'))
  const failures = []
  for (const { path, file } of entries) {
    try {
      if (file === null) rmSync(path, { force: true })
      else {
        mkdirSync(dirname(path), { recursive: true })
        copyFileSync(join(dir, file), path)
      }
    } catch (err) {
      failures.push(path + ': ' + err.message)
    }
  }
  if (failures.length) throw new Error(failures.join('\n'))
}

if (action === 'capture') {
  mkdirSync(root, { recursive: true })
  const dir = mkdtempSync(join(root, 'install-checkpoint-'))
  try { capture(dir) } catch (err) {
    rmSync(dir, { recursive: true, force: true })
    throw err
  }
  console.log(dir)
} else if ((action === 'restore' || action === 'discard') && checkpoint &&
    dirname(resolve(checkpoint)) === root && /^install-checkpoint-[a-z0-9]+$/i.test(resolve(checkpoint).slice(root.length + 1))) {
  if (action === 'restore') restore(checkpoint)
  rmSync(checkpoint, { recursive: true })
} else {
  throw new Error('Invalid install checkpoint command')
}
