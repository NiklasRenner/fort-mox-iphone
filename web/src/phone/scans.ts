/** Scanned cards that wait to be added to a collection. The scanner makes them and says what it saw (App/Scanner/ScanModel.swift);
 * whatever happens to one after that is here. */
import type { Finish } from '../api/types'
import { isFoil, likelyFinish } from '../lib/finish'
import { addStep, placeStep } from './collection'
import { Refused, change, now, query, type Step } from './db'
import { addCardStep, createStep, touch } from './decks'
import { place } from './places'
import { anyNumber, byIds, listingKey, listings, type Printing } from './printings'

/**
 * reading: the scanner is still looking at it. card: it didn't recognise it. printing: it could be one of several.
 * unsold: Cardmarket doesn't sell it, so it has no price and can't be added. ready: nothing is in the way.
 */
export type ScanState = 'reading' | 'card' | 'printing' | 'unsold' | 'ready'

export interface WaitingScan {
  id: number
  /** The photo's name. */
  uuid: string
  sessionId: number
  state: ScanState
  card: Printing | null
  finish: Finish | null
  /** The Cardmarket listing it is added as. */
  idProduct: number | null
  /** The printings it could be, best first. */
  options: Printing[]
  /** What was read on a card that wasn't recognised. */
  nameRead: string | null
}

interface Row {
  id: number; uuid: string; sessionId: number; state: 'new' | 'pending'; printingId: string | null; finish: Finish | null; versions: string | null; guesses: string | null; name: string | null
}

/** In the order they were scanned. */
export async function waitingScans(): Promise<WaitingScan[]> {
  const rows = (await query<Row>(`
    SELECT s.id, s.uuid, s.session_id, s.state, s.printing_id, s.finish, s.version_options AS versions, g.printings AS guesses, g.name
    FROM scan s LEFT JOIN scan_guess g ON g.scan_id = s.id WHERE s.state IN ('new', 'pending') ORDER BY s.id`))
    .map((r) => ({ ...r, could: (r.printingId ? r.versions : r.guesses)?.split(',') ?? [] }))
  const cards = await byIds(rows.flatMap((r) => [...(r.printingId ? [r.printingId] : []), ...r.could]))
  const known = rows.map((r) => {
    const card = r.printingId ? cards.get(r.printingId) : undefined
    return { r, card, finish: card ? r.finish ?? likelyFinish(card.finishes) : null }
  })
  const sold = await listings(known.flatMap(({ card, finish }) => (card && finish ? [{ printingId: card.id, finish }] : [])))
  return known.map(({ r, card, finish }) => {
    const idProduct = card && finish ? sold.get(listingKey(card.id, finish)) ?? null : null
    const options = r.could.flatMap((id) => cards.get(id) ?? [])
    const state = r.state === 'new' ? 'reading' : !card ? 'card' : options.length > 1 ? 'printing' : idProduct === null ? 'unsold' : 'ready'
    return { id: r.id, uuid: r.uuid, sessionId: r.sessionId, state, card: card ?? null, finish, idProduct, options, nameRead: r.name }
  })
}

/** Says which card and finish it is; without a finish, the likely one. */
export async function chooseCard(id: number, printingId: string, finish: Finish | null): Promise<void> {
  const [done] = await change([{
    sql: "UPDATE scan SET version_options = NULL, printing_id = :printing, finish = :finish WHERE id = :id AND state = 'pending'", params: { id, printing: printingId, finish },
  }])
  if (!done.count) throw new Refused('That scan is no longer waiting')
}

const among = '(SELECT value FROM json_each(:ids))'
const leave = (ids: number[]): Step => ({ sql: `UPDATE scan SET state = 'skipped' WHERE state IN ('new', 'pending') AND id IN ${among}`, params: { ids } })

/** Off the list, without being added. */
export const removeScans = async (ids: number[]): Promise<void> => { await change([leave(ids)]) }

// ----- sessions -----

/** Cards scanned after each other, for example a deck. */
export interface ScanSession {
  id: number
  name: string
  /** New scans join it. */
  open: boolean
  /** Where cards of it went before. */
  collectionId: number | null
  deckId: number | null
}

/** The open session, and the ones with cards still waiting. Newest first. */
export const scanSessions = async (): Promise<ScanSession[]> =>
  (await query<Omit<ScanSession, 'open'> & { open: number }>(`
    SELECT s.id, s.name, s.ended_at IS NULL AS open, p.collection_id, p.deck_id FROM scan_session s LEFT JOIN session_place p ON p.session_id = s.id
    WHERE s.ended_at IS NULL OR EXISTS (SELECT 1 FROM scan WHERE session_id = s.id AND state IN ('new', 'pending')) ORDER BY s.id DESC`))
    .map((s) => ({ ...s, open: !!s.open }))

const goOn = (id: number): Step => ({ sql: 'UPDATE scan_session SET ended_at = NULL WHERE id = :id', params: { id } })

/** The next cards go in a new session. Nothing happens while the open one is empty. */
export async function newScanSession(): Promise<void> {
  await change([{
    sql: `INSERT INTO scan_session (name, started_at) SELECT '', :now WHERE NOT EXISTS (
            SELECT 1 FROM scan_session s WHERE ended_at IS NULL AND NOT EXISTS (SELECT 1 FROM scan WHERE session_id = s.id AND state IN ('new', 'pending')))`,
    params: { now: now() },
  }])
}

/** The next cards go in this session. */
export const openScanSession = async (id: number): Promise<void> => { await change([goOn(id)]) }

export async function renameScanSession(id: number, name: string): Promise<void> {
  if (name.trim()) await change([{ sql: 'UPDATE scan_session SET name = :name WHERE id = :id', params: { id, name: name.trim() } }])
}

/** This card and the ones scanned after it become a session of their own. The next cards join it when they would have joined the old one. */
export async function splitScanSession(scan: number): Promise<{ id: number }> {
  const made = { step: 0 }
  const [session] = await change([
    { sql: "INSERT INTO scan_session (name, started_at, ended_at) SELECT '', :now, COALESCE(s.ended_at, :now) FROM scan_session s JOIN scan c ON c.session_id = s.id WHERE c.id = :scan", params: { scan, now: now() } },
    { sql: `UPDATE scan_session SET ended_at = NULL WHERE id = :made AND EXISTS (SELECT 1 FROM scan c JOIN scan_session s ON s.id = c.session_id WHERE c.id = :scan AND s.ended_at IS NULL)`, params: { made, scan } },
    {
      sql: `UPDATE scan SET session_id = :made WHERE id >= :scan AND state IN ('new', 'pending') AND session_id = (SELECT session_id FROM scan WHERE id = :scan)`,
      params: { made, scan },
    },
  ])
  return { id: session.row }
}

/** The cards of one session go to another, which stays. */
export async function joinScanSessions(from: number, into: number): Promise<void> {
  const open = (await scanSessions()).some((s) => s.id === from && s.open)
  await change([
    { sql: "UPDATE scan SET session_id = :into WHERE session_id = :from AND state IN ('new', 'pending')", params: { from, into } },
    ...(open ? [goOn(into)] : []),
  ])
}

/** Every card of it that still waits leaves the list. */
export async function removeScanSession(id: number): Promise<void> {
  await change([
    { sql: "UPDATE scan SET state = 'skipped' WHERE state IN ('new', 'pending') AND session_id = :id", params: { id } },
    { sql: 'UPDATE scan_session SET ended_at = :now WHERE id = :id AND ended_at IS NULL', params: { id, now: now() } },
  ])
}

// ----- adding -----

/** What to do with scanned cards that you have already: they are the ones you have, those go to the collection too, or they are new ones. */
export type OwnedToo = 'leave' | 'move' | 'again'

export interface ScansHow {
  /** The same card twice in a row are two cards, not one that was read twice. */
  repeatsToo: boolean
  owned: OwnedToo
}

/** What adding scans would do. */
export interface ScanPlan {
  /** Cards that come into the collection. */
  adds: number
  /** Cards that look scanned twice in a row, whatever you said about them. */
  twice: number
  /** Cards you have already, whatever you said about them. */
  have: number
}

interface Planned { add: WaitingScan[]; have: WaitingScan[]; twice: WaitingScan[] }

/**
 * Of which scans are left out as read twice, and which are cards you have: more copies than you have are new ones. Only cards
 * that are ready count. A basic land twice in a row is normal, so that isn't asked.
 */
async function sorted(chosen: number[], repeatsToo: boolean): Promise<Planned> {
  const all = await waitingScans(), picked = new Set(chosen)
  const ready = all.filter((s) => s.state === 'ready' && picked.has(s.id))
  const twice = ready.filter((s) => {
    const before = all.findLast((b) => b.sessionId === s.sessionId && b.id < s.id)
    return before && picked.has(before.id) && before.state === 'ready' && before.card!.id === s.card!.id && !anyNumber(s.card!)
  })
  const key = (s: WaitingScan) => `${s.card!.id} ${Number(isFoil(s.finish))}`
  const left = new Map((await query<{ printing: string; foil: number; copies: number }>(`
    SELECT COALESCE(p.printing_id, p.scryfall_id) AS printing, o.foil, COUNT(*) AS copies FROM owned_item o JOIN product p ON p.id_product = o.id_product
    WHERE COALESCE(p.printing_id, p.scryfall_id) IN ${among} GROUP BY 1, 2`, { ids: ready.map((s) => s.card!.id) })).map((o) => [`${o.printing} ${o.foil}`, o.copies]))
  const out: Planned = { add: [], have: [], twice }
  for (const s of ready) {
    if (!repeatsToo && twice.includes(s)) continue
    const copies = left.get(key(s)) ?? 0
    left.set(key(s), copies - 1)
    out[copies > 0 ? 'have' : 'add'].push(s)
  }
  return out
}

export async function scanPlan(chosen: number[], how: ScansHow): Promise<ScanPlan> {
  const { add, have, twice } = await sorted(chosen, how.repeatsToo)
  return { adds: add.length + (how.owned === 'again' ? have.length : 0), twice: twice.length, have: have.length }
}

/** The collection the cards go into, and what is the same for each of them. */
export interface ScansInto { collection: number; condition: string; unitPriceCents?: number }

/** The deck that gets them too: one you have (deckId), or a new one. */
export interface ScansDeck {
  deckId?: number
  name?: string
  format?: string
  /** Scans that lead the deck. */
  commanders: number[]
}

export interface ScansAdded {
  added: number
  /** Cards you had that came from another collection. */
  moved: number
  deckId: number | null
}

/** A deck gets every card, also the ones you had. Cards that aren't ready stay, and the session remembers where the others went. */
export async function acceptScans(chosen: number[], how: ScansHow, into: ScansInto, deck?: ScansDeck): Promise<ScansAdded> {
  const { add, have, twice } = await sorted(chosen, how.repeatsToo)
  if (!add.length && !have.length) throw new Refused('Those scans are no longer waiting')
  await place('collection', into.collection)
  if (deck?.deckId) await place('deck', deck.deckId)
  const again = how.owned === 'again', fresh = again ? [...add, ...have] : add, all = [...add, ...have].sort((a, b) => a.id - b.id)
  const steps: Step[] = [], ids = { ids: all.map((s) => s.id) }
  const moves = how.owned === 'move' ? await toMove(have, into.collection) : []
  if (moves.length) steps.push({ sql: `INSERT OR REPLACE INTO copy_place SELECT value, :to FROM json_each(:nos)`, params: { nos: moves, to: into.collection } })
  for (const s of fresh) {
    const copy = { step: steps.length }
    steps.push(
      addStep({ idProduct: s.idProduct!, quantity: 1, foil: isFoil(s.finish), note: 'Scanned', condition: into.condition, unitPriceCents: into.unitPriceCents }),
      placeStep(copy, 1, into.collection),
      { sql: "UPDATE scan SET state = 'added', copy_no = :copy WHERE id = :id", params: { id: s.id, copy } },
    )
  }
  const rest = [...(again ? [] : have), ...(how.repeatsToo ? [] : twice)].map((s) => s.id)
  if (rest.length) steps.push(leave(rest))
  let made: number | null = null
  if (deck) {
    if (!deck.deckId) made = steps.push(createStep(deck.name, deck.format)) - 1
    const target = deck.deckId ?? { step: made! }
    for (const s of all) steps.push(addCardStep(target, deck.commanders.includes(s.id) ? 'commander' : 'main', s.card!.id, s.finish!, 1))
    if (deck.deckId) steps.push(touch(deck.deckId))
  }
  const sessions = `(SELECT session_id FROM scan WHERE id IN ${among})`
  steps.push(
    { sql: `UPDATE scan_session SET ended_at = :now WHERE ended_at IS NULL AND id IN ${sessions}`, params: { ...ids, now: now() } },
    {
      sql: `INSERT OR REPLACE INTO session_place (session_id, collection_id, deck_id) SELECT id, :collection, :deck FROM scan_session WHERE id IN ${sessions}`,
      params: { ...ids, collection: into.collection, deck: made === null ? deck?.deckId ?? null : { step: made } },
    },
  )
  const done = await change(steps)
  return { added: fresh.length, moved: moves.length, deckId: made === null ? deck?.deckId ?? null : done[made].row }
}

/** The copies that go to a collection for scans of cards you have: none for the ones that are there already, else the oldest. */
async function toMove(have: WaitingScan[], to: number): Promise<number[]> {
  const rows = await query<{ id: number; printing: string; foil: number; collectionId: number }>(`
    SELECT o.id, COALESCE(p.printing_id, p.scryfall_id) AS printing, o.foil, o.collection_id FROM placed_item o JOIN product p ON p.id_product = o.id_product
    WHERE COALESCE(p.printing_id, p.scryfall_id) IN ${among} ORDER BY o.collection_id <> :to, o.id`, { ids: have.map((s) => s.card!.id), to })
  const taken = new Set<number>()
  return have.flatMap((s) => {
    const copy = rows.find((r) => !taken.has(r.id) && r.printing === s.card!.id && !!r.foil === isFoil(s.finish))
    if (copy) taken.add(copy.id)
    return copy && copy.collectionId !== to ? [copy.id] : []
  })
}
