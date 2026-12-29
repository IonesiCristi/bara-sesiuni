import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On } from 'claude-code'

const NOW = 1_800_000_000_000
const FOLDER = '/h/Library/Application Support/bara-sesiuni'
const NAME = '00000000-0000-4000-8000-000000000001'

type Line = { name?: string; host?: string; until?: number; asker?: string; verb?: string; id?: string; at?: number; soon?: boolean }

/** Stands for the machine: the bar's file, the answers and the app's window. */
function world(on: On, line: Line | string, app: { refuses?: string; entry?: string; child?: string } = {}) {
  const asked: unknown[] = []
  const answers: string[] = []
  const text = typeof line === 'string' ? line : JSON.stringify({ name: NAME, asker: 'me', verb: 'split', id: 'local_b', at: NOW, ...line })
  const clock = mock.clock(on, { now: NOW })
  mock.env(on, { HOME: '/h', CLAUDE_CODE_ENTRYPOINT: app.entry ?? 'claude-desktop', CLAUDE_CODE_HOST_SESSION_ID: 'local_me', ...(app.child && { CLAUDE_CODE_CHILD_SESSION: app.child }) })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('session.id', () => ({ value: 'me' }))
  let looked = 0
  on('fs.stat', () => {
    looked += 1

    return { value: { kind: 'file', size: text.length, mtimeMs: 1, isLink: false, version: 1 } } as never
  })
  on('fs.read', () => ({ value: text }) as never)
  on('fs.write', (_, e) => {
    answers.push(`${e.path} ${String((e as { text?: unknown; content?: unknown; data?: unknown }).text ?? JSON.stringify(e))}`)
    return { value: undefined } as never
  })
  on('mcp.call', (_, e) => {
    asked.push([e.tool, e.args])
    return { value: { isError: app.refuses !== undefined, content: [{ type: 'text', text: app.refuses ?? 'ok' }] } }
  })

  return { asked, answers, clock, looks: () => looked }
}

async function run($: Engine, clock: ReturnType<typeof world>['clock']) {
  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })
  for (let i = 0; i < 3; i++) {
    await clock.advance(400)
  }
}

test('opens the asked session beside this one, once, and says so', async ($, on) => {
  const { asked, answers, clock } = world(on, {})
  await run($, clock)
  expect(asked).toEqual([['open_session_in', { session_id: 'local_b', target: 'split' }]])
  expect(answers[0]).toContain(`${FOLDER}/answers/${NAME}.json {"isDone":false}`)
  expect(answers[1]).toContain('{"isDone":true,"text":"ok"}')
})

test('closes a half and reads the layout', async ($, on) => {
  const line = (n: number, verb: string) =>
    JSON.stringify({ name: NAME.slice(0, -1) + n, asker: 'me', verb, id: verb === 'close' ? 'local_b' : undefined, at: NOW })
  const { asked, clock } = world(on, [line(1, 'close'), line(2, 'layout')].join('\n'))
  await run($, clock)
  expect(asked).toEqual([['close_split', { session_id: 'local_b' }], ['get_window_layout', {}]])
})

test('passes on why the app refused', async ($, on) => {
  const { answers, clock } = world(on, {}, { refuses: 'no room' })
  await run($, clock)
  expect(answers[1]).toContain('"error":"no room"')
})

test("knows itself by the app's own id, also after /clear gave it a new one", async ($, on) => {
  const { asked, clock } = world(on, { host: 'local_me', asker: 'an id from before' })
  await run($, clock)
  expect(asked).toHaveLength(1)
})

test('anyone may read the layout, and then only answers', async ($, on) => {
  const { asked, answers, clock } = world(on, { host: '*', verb: 'layout' })
  await run($, clock)
  expect(asked).toEqual([['get_window_layout', {}]])
  expect(answers).toHaveLength(1)
})

for (const [name, line] of [
  ['a split that names nobody', { host: '*' }],
  ["a line for another session's own id", { host: 'local_you', asker: 'me' }],
  ['a line the bar gave up on', { until: NOW - 1 }],
  ['a line for another session', { asker: 'you' }],
  ['an old line', { at: NOW - 60_000 }],
  ['an id that is not a session', { id: 'local_b; rm' }],
  ['a name that leaves the folder', { name: '../../x' }],
  ['a verb it does not know', { verb: 'archive' }],
  ['half a line', '{"name":'],
] as const) {
  test(`leaves alone ${name}`, async ($, on) => {
    const { asked, answers, clock } = world(on, line)
    await run($, clock)
    expect(asked).toEqual([])
    expect(answers).toEqual([])
  })
}

test('does not run outside the desktop app', async ($, on) => {
  const { asked, clock } = world(on, {}, { entry: 'cli' })
  await run($, clock)
  expect(asked).toEqual([])
})

test('says nothing when it cannot read the layout and anyone may answer', async ($, on) => {
  const { answers, clock } = world(on, { host: '*', verb: 'layout' }, { refuses: 'not connected' })
  await run($, clock)
  expect(answers).toEqual([])
})

test('does not run in a session that a session started from its shell', async ($, on) => {
  const { asked, clock } = world(on, { host: 'local_me' }, { child: '1' })
  await run($, clock)
  expect(asked).toEqual([])
})

test('looks seldom at rest, and often for a while after the bar moved something', async ($, on) => {
  const count = async (line: Line) => {
    const { looks, clock } = world(on, line)
    await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })
    for (let i = 0; i < 20; i++) {
      await clock.advance(50)
    }

    return looks()
  }
  expect(await count({ verb: 'layout', host: '*', soon: true })).toBeGreaterThan(14)
})

test('a plain question about the layout does not make it hurry', async ($, on) => {
  const { looks, clock } = world(on, { verb: 'layout', host: '*' })
  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })
  for (let i = 0; i < 20; i++) {
    await clock.advance(50)
  }
  expect(looks()).toBeLessThan(6)
})
