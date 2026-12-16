// Host half of the cpp-ci bundle.
//
// Self-contained on purpose: an installed bundle is linked from the workspace
// (not copied into the profile), so a bare import such as
// "@deepseek-ai/dsh-tools" resolves against the workspace path and fails.
// We therefore register a registry-ready ToolDefinition directly: its
// "parameters" is plain JSON Schema (defineTool would only compile the same
// shape) and execute validates the arguments itself.
import { spawn } from 'node:child_process'
import { existsSync } from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const name = 'cpp-ci'
const inject = ['tools']

const CLI = fileURLToPath(new URL('../bin/cppci', import.meta.url))
const TEMPLATE = fileURLToPath(new URL('../template/', import.meta.url))
const HOME = os.homedir()
const EXTRA_PATH = [
  '/opt/homebrew/bin',
  '/opt/homebrew/opt/llvm/bin',
  path.join(HOME, '.elan', 'bin'),
  path.join(HOME, '.local', 'bin'),
  '/usr/local/bin',
]

const ACTIONS = ['doctor', 'init', 'run', 'status', 'proof', 'self-check', 'guide', 'lanes']

const PARAMETERS = {
  type: 'object',
  properties: {
    action: {
      type: 'string',
      enum: ACTIONS,
      description: 'doctor: check toolchain; init: install CI into a project directory; run: run a gate tier; status: read the last summary; proof: Lean proof lane; self-check: verify the bundled template; guide/lanes: help.',
    },
    dir: {
      type: 'string',
      description: 'Project directory (absolute or relative to the session cwd). Required for init; for run/status/proof it is the working directory so cppci can find <dir>/ci.',
    },
    tier: {
      type: 'string',
      description: 'Gate tier for action=run: fast (default), full, all, or a single lane such as compilers, cross, or proof.',
    },
    mock: {
      type: 'boolean',
      description: 'action=proof only: force offline verification without calling an external provider.',
    },
    json: {
      type: 'boolean',
      description: 'Prefer machine-readable JSON output where supported (doctor, status, proof).',
    },
  },
  required: ['action'],
}

const OUTPUT_SCHEMA = {
  type: 'object',
  additionalProperties: false,
  properties: {
    ok: { type: 'boolean' },
    action: { type: 'string' },
    exitCode: { type: 'integer' },
    output: { type: 'string' },
  },
  required: ['ok', 'action', 'exitCode', 'output'],
}

function runCli(argv, cwd) {
  return new Promise((resolve) => {
    const env = Object.assign({}, process.env, {
      PATH: EXTRA_PATH.concat([process.env.PATH || '']).join(path.delimiter),
      CPPCI_TEMPLATE: TEMPLATE,
    })
    let out = ''
    const child = spawn('python3', [CLI].concat(argv), {
      cwd: cwd && existsSync(cwd) ? cwd : process.cwd(),
      env: env,
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    const timer = setTimeout(() => {
      out += '\n[cpp_ci] timeout after 300s, killing child\n'
      child.kill('SIGKILL')
    }, 300000)
    child.stdout.on('data', (d) => { out += d.toString() })
    child.stderr.on('data', (d) => { out += d.toString() })
    child.on('error', (e) => {
      clearTimeout(timer)
      resolve({ code: 127, out: out + '\n[cpp_ci] spawn error: ' + e.message })
    })
    child.on('close', (code) => {
      clearTimeout(timer)
      resolve({ code: code === null ? 1 : code, out: out })
    })
  })
}

function buildArgv(args) {
  const action = args.action
  if (action === 'doctor') { const a = ['doctor']; if (args.json) a.push('--json'); return a }
  if (action === 'init') { return ['init', args.dir || '.'] }
  if (action === 'run') { return ['run', args.tier || 'fast'] }
  if (action === 'status') { const a = ['status']; if (args.json) a.push('--json'); return a }
  if (action === 'proof') { const a = ['proof']; if (args.mock) a.push('--mock'); if (args.json) a.push('--show'); return a }
  if (action === 'self-check') { return ['self-check'] }
  if (action === 'guide') { return ['guide'] }
  if (action === 'lanes') { return ['lanes'] }
  return null
}

function apply(ctx) {
  ctx.tools.register({
    name: 'cpp_ci',
    description: 'Run the bundled C/C++ standard CI on a project: check tools (doctor), install the CI into a CMake project (init, creates <dir>/ci), run fast/full/all gates (format, build with -Werror, ctest, clang-tidy, ASan/UBSan, compiler matrix, zig cross-compile, Lean proof), and read the last summary. Use for C/C++ build, test, lint, sanitizer, cross-compile, or formal-verification work.',
    parameters: PARAMETERS,
    output: {
      schema: OUTPUT_SCHEMA,
      render: (_args, value) => [{ type: 'text', text: value.output }],
    },
    async execute(args) {
      const action = args && args.action
      if (!ACTIONS.includes(action)) {
        return { ok: false, action: String(action), exitCode: 2, output: 'unknown action: ' + String(action) }
      }
      if (action === 'init' && (!args.dir || typeof args.dir !== 'string')) {
        return { ok: false, action: action, exitCode: 2, output: 'init requires dir (project directory)' }
      }
      const argv = buildArgv(args)
      const needsCwd = action === 'run' || action === 'status' || action === 'proof'
      const r = await runCli(argv, needsCwd ? (args.dir || process.cwd()) : (args.dir || undefined))
      const text = r.out.length > 16000 ? r.out.slice(0, 16000) + '\n... [truncated ' + (r.out.length - 16000) + ' chars]' : r.out
      return { ok: r.code === 0, action: action, exitCode: r.code, output: text }
    },
    presentCall: (args) => ({ card: 'generic', title: 'cpp_ci ' + String(args && args.action), rawInput: args }),
  })
}

export { apply, inject, name }
