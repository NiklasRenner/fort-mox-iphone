/** Scanned cards on their way to a collection: in the scanner, on Home, on the page of a session, and the ones to check. */
import type { DeckFormat, Finish } from '../../api/types'
import { frontName } from '../../lib/deck'
import { finishesToPick, isFoil, likelyFinish } from '../../lib/finish'
import { FORMATS, hasCommander } from '../../lib/formats'
import { stampOf } from '../../lib/scanLabel'
import { copyValue } from '../../lib/value'
import * as catalog from '../../phone/catalog'
import { Refused } from '../../phone/db'
import { byIds, canBeCommander, listingKey, listings, printingsOf, type Printing } from '../../phone/printings'
import { scanSessions, waitingScans, type ScanSession, type ScanState, type WaitingScan } from '../../phone/scans'

export interface ScannedCard {
  id: number
  /** The photo's name. */
  uuid: string
  state: ScanState
  /** null while it isn't known. */
  name: string | null
  printingId: string | null
  /** "HOC 32" */
  printing: string | null
  image: string | null
  finish: Finish | null
  finishes: Finish[]
  valueCents: number | null
}

/** A session as a row shows it. */
export interface SessionRow {
  id: number
  name: string
  /** New scans join it. */
  open: boolean
  cards: number
  toCheck: number
  /** Cards that can be added now. */
  ready: number
  valueCents: number
  /** Of a few cards, for a fan of them. */
  pictures: string[]
  /** Photos of a few cards to check. */
  photos: string[]
}

export interface Scanned {
  /** The open one; null when the next card starts one. */
  session: SessionRow | null
  /** Its cards, the newest first. */
  cards: ScannedCard[]
  /** Every session, the newest first. */
  sessions: SessionRow[]
  /** Cards in all sessions together. */
  count: number
}

/** The page of one session. */
export interface SessionPage {
  session: SessionRow
  /** In the order they were scanned. */
  cards: ScannedCard[]
  art: string | null
  artist: string | null
  /** Scans that can lead a deck. */
  leaders: number[]
  /** Formats whose decks have a leader. */
  ledFormats: DeckFormat[]
  /** For the deck they become. */
  deckName: string
  /** Where cards of it went before. */
  collectionId: number | null
  deckId: number | null
  /** The other sessions. */
  others: SessionRow[]
}

/** A printing to choose for a scan. */
export interface ScanOption {
  printingId: string
  name: string
  /** "PIP 339" */
  label: string
  setName: string
  image: string | null
  valueCents: number | null
  /** What marks it, where another printing has the same number, e.g. "Date stamp". */
  stamp: string | null
}

/** A scan with what it could be. */
export interface ScanToCheck {
  card: ScannedCard
  /** Cards it looks like, the printings it could be, or the other ones of a card that is known. */
  options: ScanOption[]
  /** What to search for first. */
  search: string
}

/** The printings of one card. */
export interface ScanFind { name: string; printings: ScanOption[] }

const FAN = 3, FOUND = 90
const label = (p: Printing) => `${p.setCode.toUpperCase()} ${p.collectorNumber}`
const needsYou = (state: ScanState) => state === 'card' || state === 'printing' || state === 'unsold'

async function shown(scans: WaitingScan[]): Promise<ScannedCard[]> {
  const prices = await catalog.summaries(scans.flatMap((s) => s.idProduct ?? []))
  return scans.map(({ id, uuid, state, card, finish, idProduct }) => {
    const price = idProduct === null ? undefined : prices.get(idProduct)
    return {
      id, uuid, state, name: card && frontName(card.name), printingId: card && card.id, printing: card && label(card), image: card && card.imageNormal, finish,
      finishes: card ? finishesToPick(card.finishes) : [], valueCents: price ? copyValue(price, isFoil(finish)) : null,
    }
  })
}

const rowOf = ({ id, name, open }: ScanSession, cards: ScannedCard[]): SessionRow => ({
  id, name, open, cards: cards.length, toCheck: cards.filter((c) => needsYou(c.state)).length, valueCents: cards.reduce((sum, c) => sum + (c.valueCents ?? 0), 0),
  ready: cards.filter((c) => c.state === 'ready').length,
  pictures: cards.flatMap((c) => c.image ?? []).slice(0, FAN), photos: cards.filter((c) => needsYou(c.state)).map((c) => c.uuid).slice(0, FAN),
})

/** Every scanned card that isn't in a collection yet, for the scanner and for Home. */
export async function scanned(): Promise<Scanned> {
  const [sessions, scans] = await Promise.all([scanSessions(), waitingScans()])
  const cards = await shown(scans), of = Map.groupBy(cards, (_, i) => scans[i].sessionId)
  const rows = sessions.map((s) => rowOf(s, of.get(s.id) ?? [])), session = rows.find((r) => r.open) ?? null
  return { session, cards: [...(session && of.get(session.id)) ?? []].reverse(), sessions: rows.filter((r) => r.cards), count: cards.length }
}

/** null when nothing waits in it any more. */
export async function sessionPage(id: number): Promise<SessionPage | null> {
  const [sessions, all, { sessions: rows }] = await Promise.all([scanSessions(), waitingScans(), scanned()])
  const session = sessions.find((s) => s.id === id), row = rows.find((r) => r.id === id), scans = all.filter((s) => s.sessionId === id)
  if (!session || !row) return null
  const cards = await shown(scans), leaders = scans.filter((s) => s.state === 'ready' && canBeCommander(s.card!)), face = leaders[0] ?? scans.find((s) => s.card)
  return {
    session: row, cards, art: face?.card?.imageArtCrop ?? null, artist: face?.card?.artist ?? null, leaders: leaders.map((s) => s.id), ledFormats: FORMATS.flatMap(([f]) => (hasCommander(f) ? [f] : [])),
    deckName: /^Session \d+$/.test(session.name) && leaders.length ? `${frontName(leaders[0].card!.name).split(',')[0]} deck` : session.name,
    collectionId: session.collectionId, deckId: session.deckId, others: rows.filter((r) => r !== row),
  }
}

async function options(printings: Printing[]): Promise<ScanOption[]> {
  const finish = (p: Printing) => likelyFinish(p.finishes)
  const sold = await listings(printings.map((p) => ({ printingId: p.id, finish: finish(p) }))), prices = await catalog.summaries(sold.values())
  return printings.map((p) => {
    const price = prices.get(sold.get(listingKey(p.id, finish(p))) ?? -1)
    return {
      printingId: p.id, name: frontName(p.name), label: label(p), setName: p.setName, image: p.imageNormal, valueCents: price ? copyValue(price, isFoil(finish(p))) : null, stamp: stampOf(p),
    }
  })
}

export async function scanToCheck(id: number): Promise<ScanToCheck> {
  const scan = (await waitingScans()).find((s) => s.id === id)
  if (!scan) throw new Refused('That scan is no longer waiting')
  const others = scan.state === 'printing' || !scan.card?.oracleId ? scan.options : (await printingsOf(scan.card.oracleId)).filter((p) => p.id !== scan.card!.id)
  return { card: (await shown([scan]))[0], options: await options(others), search: scan.card ? frontName(scan.card.name) : scan.nameRead ?? '' }
}

/** Every printing of the cards that a search finds. */
export async function scanFinds(q: string): Promise<ScanFind[]> {
  if (!q.trim()) return []
  const { cards } = await catalog.search({ q, unique: false, sort: 'NAME', limit: FOUND })
  const known = await byIds(cards.flatMap((c) => c.printingId ?? []))
  const found = Map.groupBy(await options([...new Set(cards.flatMap((c) => known.get(c.printingId ?? '') ?? []))]), (o) => o.name)
  return [...found].map(([name, printings]) => ({ name, printings }))
}
