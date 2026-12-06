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

let chain: Promise<unknown> = Promise.resolve()

// One pane process at a time keeps the lines in order; a hook never waits for it.
function pane($: EngineInterface, ...args: string[]) {
  chain = chain
    .then(async () => {
      const dir = await $.env.get('REXCRAFT_DIR')
      return $.process.run([dir ? `${dir}/bin/rexcraft-pane` : `${$.plugin.root}/../bin/rexcraft-pane`, ...args])
    })
    .catch(() => undefined)
}

export const register: Register = on => {
  const known = new Set<string>()
  on('agent.spawn', async ($, e, next) => {
    const res = await next(e)
    try {
      if (res.agentId && (await $.env.get('REX_BLOCK'))) {
        known.add(res.agentId)
        pane($, 'open', 'claude', res.agentId, `${e.subagentType}: ${e.description}`)
      }
    } catch {}
    return res
  }).catch(($, e, next) => next(e))

  on('session.append', async ($, e, next) => {
    try {
      if (e.agentId && known.has(e.agentId)) {
        const text = describe(e.message.content as Block[])
        if (text) pane($, 'line', 'claude', e.agentId, text)
      }
    } catch {}
    return next(e)
  }).catch(($, e, next) => next(e))

  on('agent.report', async ($, e, next) => {
    try {
      if (known.delete(e.agentId)) pane($, 'done', 'claude', e.agentId, e.text)
    } catch {}
    return next(e)
  }).catch(($, e, next) => next(e))
}
