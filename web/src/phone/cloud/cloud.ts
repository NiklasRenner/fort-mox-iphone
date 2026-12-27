/**
 * The cloud backup: one git repository of yours, that all your phones keep the same. Private or public is up to you; who can read it sees your cards
 * and what you paid, never your orders. This file has the steps, the others what goes in (format), what comes of two versions (merge), and this
 * phone's side (mine). The server's side is Core/git.
 */
import { plural } from '../../lib/format'
import { Refused, change, query } from '../db'
import { repository, type Repository } from './address'
import { read, write, type Everything, type Files } from './format'
import { apply, mine } from './mine'
import { merge, recognise } from './merge'

type Problem = 'stranger' | 'refused' | 'behind' | 'unreachable' | 'other'
type Answer<T> = T | { problem: Problem; said: string; fingerprint?: string }
/** Core/git/remote.h */
export type Git = (request: string) => Promise<string>
let git: Git | undefined
export const connectGit = (g: Git) => { git = g }
const ask = async <T>(request: object) => JSON.parse(await git!(JSON.stringify(request))) as T

/** off: there is none; choosing: the repository had a backup already, and you haven't said yet what to do with it. */
export type CloudState = 'off' | 'choosing' | 'on'
export interface CloudView {
  state: CloudState
  /** "github.com/you/cards" */
  name: string | null
  /** Where you give this phone's key to the site. */
  keyPage: string | null
}
/** both: put them together; cloud: the backup takes the place of what is on this phone; phone: the other way round. */
export type CloudChoice = 'both' | 'cloud' | 'phone'
/** trust: is this the server's `fingerprint`?; choose: what to do with the backup that is there; away: the server can't be reached, try later; done: both sides are the same. */
export type CloudStepKind = 'trust' | 'choose' | 'away' | 'done'
export interface CloudStep {
  step: CloudStepKind
  fingerprint: string | null
  /** What the backup holds, to choose by. */
  cards: number
  decks: number
  lists: number
  /** Another phone picked printings: cards and prices must be matched again, Updates.start(.links). */
  rematch: boolean
}

type Key = 'place' | 'server' | 'base' | 'sent' | 'late'
const kept = async () => new Map((await query<{ key: Key; value: string }>('SELECT key, value FROM cloud')).map((r) => [r.key, r.value]))
const keep = (key: Key, value: string) => ({ sql: 'INSERT OR REPLACE INTO cloud (key, value) VALUES (:key, :value)', params: { key, value } })
const forget = (...some: Key[]) => ({ sql: 'DELETE FROM cloud WHERE key IN (SELECT value FROM json_each(:some))', params: { some } })

export async function cloud(): Promise<CloudView> {
  const known = await kept(), place = known.get('place')
  if (!place) return { state: 'off', name: null, keyPage: null }
  const { name, keyPage } = repository(place)
  return { state: known.has('base') || known.has('sent') ? 'on' : 'choosing', name, keyPage }
}

/** What an address leads to, or null while it isn't one. */
export const cloudAt = (address: string): Promise<CloudView | null> => {
  try {
    const { name, keyPage } = repository(address)
    return Promise.resolve({ state: 'off', name, keyPage })
  } catch { return Promise.resolve(null) }
}

const step = (kind: CloudStepKind, more: Partial<CloudStep> = {}): CloudStep => ({ step: kind, fingerprint: null, cards: 0, decks: 0, lists: 0, rematch: false, ...more })

// ----- the server -----

interface Head { head: string | null; branch: string; url: string }
interface Stranger { stranger: string }

class Unreachable extends Refused {}

function told(at: Repository, problem: Problem, said: string): Refused {
  const why = said.trim().split('\n')[0].replace(/^((ERROR|fatal|remote|error):\s*)+/i, '')
  if (/read.?only|write access|not allowed to push|deny updating|denied to deploy key/i.test(said)) return new Refused("This phone's key may only read there. Allow it to write as well.")
  if (/protected branch|pre-receive hook/i.test(said)) return new Refused(`${at.name} doesn't take changes from this phone. May its key write, and is the main branch not protected?`)
  switch (problem) {
    case 'refused': return new Refused(`${at.name.split('/')[0]} doesn't know this phone's key. Add it there first.`)
    case 'unreachable': return new Unreachable(`${at.name.split('/')[0]} can't be reached.`)
    case 'stranger': return new Refused(`${at.name.split('/')[0]} isn't the server it was before, so nothing was sent. If its owner changed its key, disconnect and connect again.`)
    case 'behind': return new Refused('Another phone keeps backing up at the same time. Try again in a moment.')
    case 'other': return /not found|cannot find|does not appear to be a git repository|does not exist/i.test(said)
      ? new Refused(`There is no repository ${at.name}, or this phone's key isn't added to it.`) : new Refused(`${at.name}: ${why}`)
  }
}

/** The newest commit there, now also on this phone. */
async function fetch(at: Repository, trusted: string[]): Promise<Head | Stranger> {
  let failed: { problem: Problem; said: string } | undefined
  for (const url of at.urls) {
    const answer = await ask<Answer<Omit<Head, 'url'>>>({ do: 'fetch', url, trusted })
    if (!('problem' in answer)) return { ...answer, url }
    if (answer.problem === 'stranger' && !trusted.length) return { stranger: answer.fingerprint! }
    failed ??= answer
    if (answer.problem !== 'unreachable') break
  }
  throw told(at, failed!.problem, failed!.said)
}

const files = (commit: string) => ask<{ files: Files | null; others: string[] }>({ do: 'read', commit })
/** What the desktop app writes. */
const DESKTOP = ['collection.jsonl', 'orders.jsonl']

async function backupIn(head: string): Promise<Everything | null> {
  const { files: found, others } = await files(head)
  if (DESKTOP.every((f) => others.includes(f))) throw new Refused("This is the desktop app's backup. Make a new repository for the phone.")
  return found && read(found)
}

// ----- the steps -----

/** One at a time, whoever asks. */
let last: Promise<unknown> = Promise.resolve()
function inTurn<T>(work: () => Promise<T>): Promise<T> {
  const mine = last.then(work, work)
  last = mine.catch(() => {})
  return mine
}

/** `trusted`: the fingerprint you said yes to. Nothing is remembered until the server lets this phone in. */
export const cloudConnect = (address: string, trusted?: string): Promise<CloudStep> => inTurn(async () => {
  const at = repository(address)
  const found = await fetch(at, at.trusted.length ? at.trusted : trusted ? [trusted] : [])
  if ('stranger' in found) return step('trust', { fingerprint: found.stranger })
  const theirs = found.head ? await backupIn(found.head) : null
  await change([forget('base', 'sent', 'server'), keep('place', address.trim()), ...(trusted && !at.trusted.length ? [keep('server', trusted)] : [])])
  const own = await mine()
  if (!theirs || !(own.cards.some((c) => !c.gone) || own.lists.length || own.decks.length)) {
    try { return await sync('both') } catch (e) {
      // a place that can't be written to is no backup
      if (!theirs) await change([forget('place', 'server', 'sent')])
      throw e
    }
  }
  return step('choose', { cards: theirs.cards.filter((c) => !c.gone).length, decks: theirs.decks.length, lists: theirs.lists.length })
})

export const cloudChoose = (choice: CloudChoice): Promise<CloudStep> => inTurn(() => sync(choice))
export const cloudSync = (): Promise<CloudStep> => inTurn(() => sync().catch((e: unknown) => {
  if (e instanceof Unreachable) return step('away')
  throw e
}))
/** The repository stays as it is. */
export const cloudLeave = (): Promise<void> => inTurn(async () => { await change([forget('place', 'server', 'base', 'sent')]) })

const sameFiles = (a: Files, b: Files) => Object.keys(a).every((name) => a[name] === b[name])

/** Something changed on this phone since the last time. Asks nobody. */
export const cloudWaits = (): Promise<boolean> => inTurn(async () => {
  const base = (await kept()).get('base')
  if (!base) return false
  const { files: found } = await files(base)
  return !found || !sameFiles(write(await mine()), found)
})

const TRIES = 6

async function sync(choice?: CloudChoice): Promise<CloudStep> {
  let rematch = false
  for (let i = 0; i < TRIES; i++) {
    const known = await kept(), place = known.get('place')
    if (!place) throw new Refused('There is no cloud backup yet.')
    const at = repository(place), server = known.get('server')
    const trusted = at.trusted.length ? at.trusted : server ? [server] : []
    const found = await fetch(at, trusted)
    if ('stranger' in found) throw told(at, 'stranger', '')

    // what was on its way last time may have arrived without this phone hearing of it
    const sent = known.get('sent')
    const arrived = !!sent && !!found.head && (await files(sent)).files !== null && (await ask<{ holds: boolean }>({ do: 'holds', head: found.head, commit: sent })).holds
    const base = arrived ? sent : known.get('base')
    const theirs = found.head ? await backupIn(found.head) : null
    if (!base && !choice && theirs) return step('choose', { cards: theirs.cards.filter((c) => !c.gone).length, decks: theirs.decks.length, lists: theirs.lists.length })
    if (base && !theirs) throw new Refused(`The backup is no longer in ${at.name}. Your cards are still on this phone. To put it back, disconnect and connect again.`)

    const own = await mine()
    let result: Everything = own
    if (theirs && choice !== 'phone') {
      const before = base ? (await files(base)).files : null
      const { mine: same, renamed } = recognise(own, theirs, !base)
      result = choice === 'cloud' ? theirs : merge(before ? read(before) : undefined, same, theirs)
      // the collection that a new phone starts with isn't one of yours
      const [only, ...more] = same.collections
      if (!base && !more.length && theirs.collections.length && !theirs.collections.some((c) => c.id === only?.id) && !result.cards.some((c) => c.in === only?.id && !c.gone))
        result = { ...result, collections: result.collections.filter((c) => c.id !== only?.id) }
      result = read(write(result))
      const nothingNew = base === found.head && sameFiles(write(own), write(result))
      try {
        if (!nothingNew) await apply(same, result, renamed, own.at, [keep('base', found.head!), forget('sent')], choice === 'cloud')
      } catch (e) {
        // you changed something meanwhile
        if (e instanceof Error && e.message.includes('cloud.value')) continue
        throw e
      }
      rematch ||= JSON.stringify(own.links) !== JSON.stringify(result.links)
      // orders of this phone may have found their cards, or the other way round
      if (!nothingNew) result = await mine()
    }

    const { commit } = await ask<{ commit: string }>({ do: 'commit', parent: found.head, files: write(result), message: plural(result.cards.filter((c) => !c.gone).length, 'card') })
    if (commit !== found.head) {
      await change([keep('sent', commit)])
      const answer = await ask<Answer<object>>({ do: 'push', url: found.url, trusted, commit, branch: found.branch })
      if ('problem' in answer) {
        if (answer.problem === 'behind') { choice = choice === 'phone' ? choice : undefined; continue }
        throw told(at, answer.problem, answer.said)
      }
    }
    if (known.get('base') !== commit || known.has('sent')) await change([keep('base', commit), forget('sent')])
    return step('done', { rematch })
  }
  throw told(repository((await kept()).get('place')!), 'behind', '')
}
