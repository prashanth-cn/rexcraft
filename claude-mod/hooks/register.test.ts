import { expect, mock, test } from 'claude-code/testing'

const RUN = { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false }

const rig = ($: any, on: any, env: Record<string, string>) => {
  const calls: string[][] = []
  const bins: string[] = []
  mock.env(on, env)
  on('process.run', (_: unknown, e: { argv: string[] }) => (bins.push(e.argv[0]), calls.push(e.argv.slice(1)), { value: RUN }))
  on('agent.spawn', (_: unknown, e: { subagentType: string }) => ({ model: 'm', agentId: `id-${e.subagentType}` }))
  on('agent.report', (_: unknown, e: { text: string }) => ({ text: e.text }))
  return Object.assign(calls, { bins })
}

const row = (agentId: string | undefined, content: object[]) => ({
  message: { type: 'assistant' as const, role: 'assistant' as const, content },
  door: 'response' as const,
  origin: { kind: 'model' } as any,
  uuid: `u-${Math.random()}`,
  agentId,
})

test('spawn opens a pane, rows add lines, the report finishes it', async ($, on) => {
  const calls = rig($, on, { REX_BLOCK: 'b1' })
  await $.agent.spawn({ prompt: 'p', description: 'list files', subagentType: 'Explore' })
  await $.session.append(row('id-Explore', [{ type: 'text', text: 'looking\n  around' }]))
  await $.session.append(row('id-Explore', [{ type: 'tool_use', id: 't', name: 'Read', input: { file_path: '/a/b' } }]))
  await $.session.append(row('id-Explore', [{ type: 'tool_result', tool_use_id: 't', content: 'x' }]))
  await $.session.append(row('id-Explore', [{ type: 'tool_result', tool_use_id: 't', content: 'x', is_error: true }]))
  await $.agent.report({ agentId: 'id-Explore', subagentType: 'Explore', provider: { plugin: 'engine', tier: 'core' }, status: 'completed', text: 'the answer' } as any)
  await new Promise(r => setTimeout(r, 100))

  expect(calls).toEqual([
    ['open', 'claude', 'id-Explore', 'Explore: list files'],
    ['line', 'claude', 'id-Explore', 'looking around'],
    ['line', 'claude', 'id-Explore', '→ Read /a/b'],
    ['line', 'claude', 'id-Explore', '✓'],
    ['line', 'claude', 'id-Explore', '✗'],
    ['done', 'claude', 'id-Explore', 'the answer'],
  ])
})

test('REXCRAFT_DIR picks the pane helper, else it sits beside the plugin', async ($, on) => {
  const calls = rig($, on, { REX_BLOCK: 'b1', REXCRAFT_DIR: '/opt/rexcraft' })
  await $.agent.spawn({ prompt: 'p', description: 'd', subagentType: 'Explore' })
  await new Promise(r => setTimeout(r, 100))
  expect(calls.bins).toEqual(['/opt/rexcraft/bin/rexcraft-pane'])
})

test('without REXCRAFT_DIR the helper is found next to the plugin', async ($, on) => {
  const calls = rig($, on, { REX_BLOCK: 'b1' })
  await $.agent.spawn({ prompt: 'p', description: 'd', subagentType: 'Explore' })
  await new Promise(r => setTimeout(r, 100))
  expect(calls.bins.length).toBe(1)
  expect(calls.bins[0].endsWith('/../bin/rexcraft-pane')).toBe(true)
})

test('hidden system-reminder context never reaches the pane', async ($, on) => {
  const calls = rig($, on, { REX_BLOCK: 'b1' })
  await $.agent.spawn({ prompt: 'p', description: 'd', subagentType: 'Explore' })
  await $.session.append(row('id-Explore', [
    { type: 'text', text: '<system-reminder>secret\ncontext</system-reminder>' },
    { type: 'text', text: 'keep <system-reminder>x</system-reminder>this' },
    { type: 'text', text: 'cut <system-reminder>unterminated' },
  ]))
  await new Promise(r => setTimeout(r, 100))
  expect(calls.slice(1)).toEqual([['line', 'claude', 'id-Explore', 'keep this  cut']])
})

test('rows without an agentId, or of an unknown agent, call nothing', async ($, on) => {
  const calls = rig($, on, { REX_BLOCK: 'b1' })
  await $.session.append(row(undefined, [{ type: 'text', text: 'main' }]))
  await $.session.append(row('other', [{ type: 'text', text: 'stray' }]))
  await new Promise(r => setTimeout(r, 100))
  expect(calls).toEqual([])
})

test('outside Rex nothing is called and the spawn still resolves', async ($, on) => {
  const calls = rig($, on, {})
  const res = await $.agent.spawn({ prompt: 'p', description: 'd', subagentType: 'Explore' })
  await $.session.append(row('id-Explore', [{ type: 'text', text: 'x' }]))
  await new Promise(r => setTimeout(r, 100))
  expect(res).toMatchObject({ agentId: 'id-Explore' })
  expect(calls).toEqual([])
})

test('a failing pane process never breaks the spawn', async ($, on) => {
  mock.env(on, { REX_BLOCK: 'b1' })
  on('process.run', () => { throw new Error('boom') })
  on('agent.spawn', () => ({ model: 'm', agentId: 'a' }))
  expect(await $.agent.spawn({ prompt: 'p', description: 'd', subagentType: 'Explore' })).toMatchObject({ agentId: 'a' })
})
