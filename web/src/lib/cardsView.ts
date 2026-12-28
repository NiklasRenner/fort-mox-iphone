import type { CardSummary, CollectionEntry, SearchSort } from '../api/types'
import { gain, gainPct, lastAdded, monthPct, type OwnedRow } from './collectionFilter'
import { printingKey } from './listings'
import { copyValue } from './value'

/** What the Cards page can sort by. Your cards are sorted here; the whole catalogue by the database, which only knows some of them. */
export type CardsSort = 'value' | 'name' | 'newest' | 'set' | 'gain' | 'gainPct' | 'change' | 'copies' | 'added'

const FOR_ALL_CARDS: Partial<Record<CardsSort, SearchSort>> = { value: 'PRICE', name: 'NAME', newest: 'NEWEST', set: 'SET' }

/** The ones a view can sort by, in the order you choose them from. */
export const sortsFor = (owned: boolean): CardsSort[] =>
  (['newest', 'value', 'name', 'set', 'added', 'change', 'gain', 'gainPct', 'copies'] as const).filter((s) => owned || FOR_ALL_CARDS[s])

/** The sort for a view: the one asked for if that view has it, else the view's default. */
export function sortFor(asked: CardsSort | undefined, owned: boolean, query: string): CardsSort {
  if (asked && (owned || FOR_ALL_CARDS[asked])) return asked
  if (owned) return 'value'
  return query.trim() ? 'name' : 'newest'
}

export const catalogueSort = (s: CardsSort): SearchSort => FOR_ALL_CARDS[s] ?? 'NAME'

const desc = (f: (e: CollectionEntry) => number | null) => (a: CollectionEntry, b: CollectionEntry) =>
  (f(b) ?? -Infinity) - (f(a) ?? -Infinity)
const byName = (a: CollectionEntry, b: CollectionEntry) => a.card.name.localeCompare(b.card.name)

export const ownedSorters: Record<CardsSort, (a: OwnedRow, b: OwnedRow) => number> = {
  value: desc((e) => e.valueCents ?? 0),
  name: byName,
  newest: (a, b) => (b.card.releasedAt ?? '').localeCompare(a.card.releasedAt ?? '') || byName(a, b),
  set: (a, b) => (a.card.setName ?? '').localeCompare(b.card.setName ?? '') || byName(a, b),
  gain: desc(gain),
  gainPct: desc(gainPct),
  change: desc(monthPct),
  copies: (a, b) => b.quantity - a.quantity || byName(a, b),
  added: (a, b) => {
    const x = lastAdded(a), y = lastAdded(b)
    return y.day.localeCompare(x.day) || y.id - x.id || byName(a, b)
  },
}

/** The price on a card's tile: one copy of the printing in the picture. */
const shownValue = (e: OwnedRow) => copyValue(e.card, e.cardFoil ?? e.foil)

/** "Value" in the grid goes by the price on the tile; ownedSorters has it by the table's Value column. */
export const gridSorters: Partial<typeof ownedSorters> = {
  value: (a, b) => (shownValue(b) ?? -Infinity) - (shownValue(a) ?? -Infinity),
}

/**
 * Copies you own, for marking catalogue results: per printing (every listing and finish of it) and per card (every
 * printing), since "one per card" rows stand for all of a card's printings.
 */
export function ownedCounts(entries: CollectionEntry[]) {
  const byPrinting = new Map<string, number>()
  const byCard = new Map<string, number>()
  for (const e of entries) {
    const p = printingKey(e.card)
    byPrinting.set(p, (byPrinting.get(p) ?? 0) + e.quantity)
    const c = cardKey(e.card)
    byCard.set(c, (byCard.get(c) ?? 0) + e.quantity)
  }
  return {
    of: (card: CardSummary, perCard: boolean) =>
      (perCard ? byCard.get(cardKey(card)) : byPrinting.get(printingKey(card))) ?? 0,
  }
}

const cardKey = (c: CardSummary) => c.oracleId ?? `n${c.name}`

/**
 * "One per card" for owned rows: every printing and finish of a card in one row. Quantity, value, paid and gain add
 * up; the value of one copy (and a month ago) is the average over the copies that have one, so its change in percent
 * is also the total's. The row shows the
 * card by a printing in `preferred` (product ids: a deck's own printing) if it has one, else by its most
 * valuable printing; it reads as foil only when every copy is.
 */
export function groupByCard(rows: OwnedRow[], preferred: ReadonlySet<number> = new Set()): OwnedRow[] {
  const groups = new Map<string, OwnedRow[]>()
  for (const r of rows) {
    const k = cardKey(r.card)
    const g = groups.get(k)
    if (g) g.push(r); else groups.set(k, [r])
  }
  return [...groups.values()].map((parts) => (parts.length === 1 ? parts[0] : merge(parts, preferred)))
}

function merge(parts: OwnedRow[], preferred: ReadonlySet<number>): OwnedRow {
  const flat = parts.flatMap((p) => p.parts ?? [p])
  const sum = (f: (e: CollectionEntry) => number) => flat.reduce((n, e) => n + f(e), 0)
  const average = (unit: (e: CollectionEntry) => number | null) => {
    const known = flat.filter((e) => unit(e) !== null)
    const qty = known.reduce((n, e) => n + e.quantity, 0)
    return qty === 0 ? null : Math.round(known.reduce((n, e) => n + unit(e)! * e.quantity, 0) / qty)
  }
  const best = [...flat].sort((a, b) => Number(preferred.has(b.card.idProduct)) - Number(preferred.has(a.card.idProduct))
    || (b.unitValueCents ?? 0) - (a.unitValueCents ?? 0))[0]
  const valued = flat.filter((e) => e.valueCents !== null)
  return {
    card: best.card,
    cardFoil: best.foil,
    foil: flat.every((e) => e.foil),
    quantity: sum((e) => e.quantity),
    unitValueCents: average((e) => e.unitValueCents),
    valueCents: valued.length ? valued.reduce((n, e) => n + e.valueCents!, 0) : null,
    paidCents: sum((e) => e.paidCents),
    pricedQuantity: sum((e) => e.pricedQuantity),
    // a month ago only compares when it covers the same copies as today's value
    unitValuePrevCents: valued.every((e) => e.unitValuePrevCents !== null) ? average((e) => e.unitValuePrevCents) : null,
    itemIds: flat.flatMap((e) => e.itemIds),
    copies: flat.flatMap((e) => e.copies),
    parts: flat,
  }
}
