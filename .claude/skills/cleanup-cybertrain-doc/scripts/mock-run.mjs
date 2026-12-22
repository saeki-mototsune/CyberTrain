// Runs workflow.js with stand-ins for the Workflow tool's hooks, so that a
// change to the script can be checked for syntax and control flow without
// spawning an agent. Every agent() returns a canned value of its schema.
//
//   node mock-run.mjs TASK [ARGS.json]
//
// Prints one line per agent() call (phase, label, prompt size) and the
// script's return value.

import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const source = readFileSync(join(here, '..', 'workflow.js'), 'utf8').replace(/^export const meta/m, 'const meta')
const task = process.argv[2]
const extra = process.argv[3] ? JSON.parse(readFileSync(process.argv[3], 'utf8')) : {}

const canned = schema => {
  const p = schema.properties
  if (p.wholeFile) return { wholeFile: 'keep', findings: [{ where: 'x', problem: 'y', evidence: 'z', action: 'delete' }] }
  if (p.notText) return { files: [{ file: 'cybertrain/a.rb', notes: ['n1'] }, { file: 'spikes/NOTES.md', notes: ['n2', 'n3'] }], notText: ['x'] }
  if (p.outcome) return { outcome: ['removed', 'still-differs', 'kept-public'][calls % 3], programRun: 'p', filesChanged: ['f'], summary: 's', commit: 'abc' }
  if (p.items && p.items.items.properties.workaroundEvidence && !p.items.items.properties.upstream) {
    return { items: ['K', 'M', 'O', 'P'].map(id => ({ id, upstreamEvidence: 'u', workaroundEvidence: 'w' })) }
  }
  if (p.workQuality) return { filesChanged: ['f'], summary: 's', workQuality: calls % 5 ? 'good' : 'redone', deleted: [], unresolved: [] }
  if (p.filesChanged) return { filesChanged: ['f'], summary: 's', evidenceOpened: ['c.rb'], deleted: ['D7'], unresolved: [] }
  if (p.items && p.items.items.properties.registerStatus) {
    return { items: Array.from({ length: 14 }, (_, i) => ({ id: `I${i}`, title: 't', registerStatus: 'open' })) }
  }
  return { items: [{ id: 'I0', upstream: 'fixed', upstreamEvidence: 'e', inPin: 'yes', workaround: 'in place', established: 'read', statusLine: 's' }] }
}

let calls = 0
const hooks = {
  args: { task, ...extra },
  agent: async (prompt, opts = {}) => {
    calls += 1
    if (!opts.model) throw new Error(`"${opts.label}" names no model: every agent() takes one of the tiers in M`)
    console.log(`${String(opts.phase).padEnd(7)} ${String(opts.model).padEnd(7)} ${String(opts.label).padEnd(44)} ${prompt.length} chars`)
    if (/\bundefined\b|\[object Object\]/.test(prompt)) throw new Error(`prompt of "${opts.label}" interpolates a missing value`)
    return opts.schema ? canned(opts.schema) : 'text'
  },
  parallel: thunks => Promise.all(thunks.map(t => t().catch(() => null))),
  pipeline: (items, ...stages) => Promise.all(items.map(async (item, i) => {
    let value = item
    try {
      for (const stage of stages) value = await stage(value, item, i)
      return value
    } catch (e) {
      console.log(`pipeline item ${i} dropped: ${e.message}`)
      return null
    }
  })),
  phase: () => {},
  log: m => console.log(`log     ${m}`),
  budget: { total: null, spent: () => 0, remaining: () => Infinity },
}

const AsyncFunction = (async () => {}).constructor
const run = new AsyncFunction(...Object.keys(hooks), `${source}\nreturn undefined`)
const result = await run(...Object.values(hooks))
console.log(`${calls} agents`)
console.log(JSON.stringify(result, null, 1))
