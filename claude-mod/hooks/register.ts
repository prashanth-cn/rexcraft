import type { EngineInterface, Register } from 'claude-code'

type Block = { type: string; [k: string]: unknown }

const flat = (v: unknown, n: number) => String(v ?? '').replace(/\s+/g, ' ').trim().slice(0, n)

const visible = (v: unknown) => String(v ?? '').replace(/<system-reminder>[\s\S]*?(<\/system-reminder>|$)/g, '')

const firstArg = (input: unknown) => {
  const v = input && typeof input === 'object' ? Object.values(input)[0] : undefined
  return flat(typeof v === 'string' ? v : JSON.stringify(v), 120)
}

const describe = (blocks: readonly Block[]) =>
  blocks
    .map(b =>
      b.type === 'text' ? flat(visible(b.text), 200)
      : b.type === 'tool_use' ? `→ ${flat(b.name, 40)} ${firstArg(b.input)}`.trim()
      : b.type === 'tool_result' ? (b.is_error ? '✗' : '✓')
      : '',
    )
    .filter(Boolean)
    .join('  ')

type Queue = { chain: Promise<unknown> }

// One pane process at a time keeps the lines in order; a hook never waits for it.
const pane = ($: EngineInterface, q: Queue, ...args: string[]) => {
  q.chain = q.chain
    .then(async () => {
      const dir = await $.env.get('REXCRAFT_DIR')
      return $.process.run([dir ? `${dir}/bin/rexcraft-pane` : `${$.plugin.root}/../bin/rexcraft-pane`, ...args])
    })
    .catch(() => undefined)
}

export const register: Register = on => {
  const known = new Map<string, string>()
  const seen = new Map<string, number>()
  const queue: Queue = { chain: Promise.resolve() }

  on('agent.spawn', async ($, e, next) => {
    const res = await next(e)
    try {
      const meta = e as { isTeammate?: boolean; workflow?: unknown }
      if (meta.isTeammate || meta.workflow) return res
      if (res.agentId && (await $.env.get('REX_BLOCK'))) {
        const n = (seen.get(res.agentId) ?? 0) + 1
        seen.set(res.agentId, n)
        const paneId = n === 1 ? res.agentId : `${res.agentId}-${n}`
        known.set(res.agentId, paneId)
        pane($, queue, 'open', 'claude', paneId, `${e.subagentType}: ${e.description}`)
      }
    } catch {}
    return res
  }).catch(($, e, next) => next(e))

  on('session.append', async ($, e, next) => {
    try {
      const paneId = e.agentId ? known.get(e.agentId) : undefined
      const msg = e.message as { type?: string; isMeta?: boolean; content?: Block[] }
      if (paneId && !msg.isMeta && msg.type !== 'attachment' && msg.type !== 'system' && Array.isArray(msg.content)) {
        const text = describe(msg.content)
        if (text) pane($, queue, 'line', 'claude', paneId, text)
      }
    } catch {}
    return next(e)
  }).catch(($, e, next) => next(e))

  on('agent.report', async ($, e, next) => {
    try {
      const paneId = known.get(e.agentId)
      if (paneId) {
        known.delete(e.agentId)
        pane($, queue, 'done', 'claude', paneId, e.text)
      }
    } catch {}
    return next(e)
  }).catch(($, e, next) => next(e))
}
