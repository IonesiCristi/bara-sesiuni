import type { EngineInterface, Register } from 'claude-code'

/**
 * The bar is an app of its own (~/code/bara-sesiuni). Only a session on screen may ask
 * the Claude app to show a second session beside it or to close that half again, so the
 * bar writes one line here and the session it names asks. This mod does nothing else.
 */
const SESSION_ID = /^local_[A-Za-z0-9-]{1,64}$/
const NAME = /^[0-9a-f-]{36}$/
/** While the bar moves something each look counts; at rest one in five does. */
const LOOK_MS = 50
const REST_LOOKS = 5
const BUSY_LOOKS = 100
/** A line older than this is no longer what the person wants, whatever it says itself. */
const FRESH_MS = 15_000
/** The bar's word for "whoever is there": only for reading the layout, which every session sees the same. */
const ANYONE = '*'

type Verb = 'split' | 'close' | 'layout'
/** `host` is the app's own id of the session that must ask; `asker` is Claude Code's, which /clear changes. */
type Ask = { name: string; host: string; asker: string; verb: Verb; id: string; at: number; until: number; soon: boolean }
type Me = { host: string; cli: string }
/** `text` is the app's own answer: the bar reads the layout from it. */
type Answer = { text?: string; error?: string }

const CALLS: Record<Verb, (id: string) => [tool: string, args: Record<string, unknown>]> = {
  split: id => ['open_session_in', { session_id: id, target: 'split' }],
  close: id => ['close_split', { session_id: id }],
  layout: () => ['get_window_layout', {}],
}

let isWatching = false
let seen = ''
let looks = 0
let busyUntil = 0
const taken = new Set<string>()

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const started = await next(e)
    await watch($)

    return started
  })
}

async function watch($: EngineInterface): Promise<void> {
  // A session off screen has no surface yet, so the app is known by how it starts a session.
  if (isWatching || (await $.env.get('CLAUDE_CODE_ENTRYPOINT')) !== 'claude-desktop') {
    return
  }
  // A `claude -p` that a session starts has that session's id, but no window.
  if (await $.env.get('CLAUDE_CODE_CHILD_SESSION')) {
    return
  }
  isWatching = true
  const folder = `${await $.env.get('HOME')}/Library/Application Support/bara-sesiuni`
  const host = (await $.env.get('CLAUDE_CODE_HOST_SESSION_ID')) ?? ''
  let isLooking = false
  $.clock.every(LOOK_MS, () => {
    looks += 1
    if (isLooking || (looks > busyUntil && looks % REST_LOOKS !== 0)) {
      return
    }
    isLooking = true
    void look($, folder, host).finally(() => {
      isLooking = false
    })
  })
}

async function look($: EngineInterface, folder: string, host: string): Promise<void> {
  const file = `${folder}/requests.jsonl`
  let text: string
  try {
    const { size, mtimeMs } = await $.fs.stat(file)
    if (`${size} ${mtimeMs}` === seen) {
      return
    }
    text = await $.fs.read(file)
    // Only now: a read that failed is tried again at the next look.
    seen = `${size} ${mtimeMs}`
  } catch {
    // The bar is not installed or not started yet.
    return
  }
  const asks = text.split('\n').flatMap(line => parse(line) ?? [])
  if (asks.length === 0) {
    return
  }
  if (asks.some(ask => ask.soon)) {
    busyUntil = looks + BUSY_LOOKS
  }
  const [cli, now] = [await $.session.id(), await $.clock.now()]
  for (const ask of asks) {
    if (!isMine(ask, { host, cli }) || now > ask.until || now - ask.at > FRESH_MS || taken.has(ask.name)) {
      continue
    }
    taken.add(ask.name)
    // Not waited for: a slow window must not keep the next question waiting.
    void answer($, ask, `${folder}/answers/${ask.name}.json`)
  }
}

function isMine(ask: Ask, me: Me): boolean {
  if (ask.host === ANYONE) {
    return ask.verb === 'layout'
  }

  return ask.host === '' ? ask.asker === me.cli : ask.host === me.host
}

async function answer($: EngineInterface, ask: Ask, file: string): Promise<void> {
  try {
    if (ask.host !== ANYONE) {
      await $.fs.write(file, JSON.stringify({ isDone: false }))
    }
    const said = await askApp($, ask)
    if (ask.host === ANYONE && said.error !== undefined) {
      // All sessions answer into one file: one that cannot must not speak before one that can.
      return
    }
    await $.fs.write(file, JSON.stringify({ isDone: true, ...said }))
  } catch {
    // The bar stops waiting by itself.
  }
}

function parse(line: string): Ask | undefined {
  try {
    const { name, host = '', asker = '', verb, id = '', at, until = Infinity, soon = false } = JSON.parse(line) as Partial<Ask>
    const isKnown = verb === 'layout' || ((verb === 'split' || verb === 'close') && SESSION_ID.test(id))
    const isWhole = [host, asker].every(one => typeof one === 'string') && [at, until].every(one => typeof one === 'number')
    if (isKnown && isWhole && NAME.test(name ?? '')) {
      return { name: name!, host, asker, verb, id, at: at!, until, soon: soon === true || verb !== 'layout' }
    }
  } catch {
    // Half a line, or none.
  }

  return undefined
}

async function askApp($: EngineInterface, { verb, id }: Ask): Promise<Answer> {
  const [tool, args] = CALLS[verb](id)
  try {
    const { isError, content } = await $.mcp.call('ccd_window', tool, args)
    const text = content.flatMap(block => (block.type === 'text' ? [String(block.text)] : [])).join(' ')

    return isError ? { error: text.slice(0, 300) } : { text }
  } catch (error) {
    return { error: String(error).slice(0, 300) }
  }
}
