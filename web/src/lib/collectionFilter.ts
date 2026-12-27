import type { CollectionEntry } from '../api/types'
import { pctChange } from './format'

/**
 * The filters that only make sense for cards you own: finish of the copy, purchase date range and gain. Everything
 * else (name, set, rarity, price, colours, ...) is the search query (phone/cardQuery), for your cards and
 * the whole catalogue alike.
 */
export interface CollectionFilter {
  finish: 'all' | 'foil' | 'nonfoil'
  /** yyyy-MM-dd, inclusive. */
  boughtFrom: string
  boughtTo: string
  gain: 'all' | 'up' | 'down'
}

/**
 * A collection row; "one per card" rows also carry the printing + finish rows they add up (see cardsView.groupByCard),
 * and whether the printing they are shown by is the foil copy.
 */
export type OwnedRow = CollectionEntry & { parts?: CollectionEntry[]; cardFoil?: boolean }

export const emptyFilter: CollectionFilter = { finish: 'all', boughtFrom: '', boughtTo: '', gain: 'all' }

/** Gain on the copies whose purchase price we know. */
export function gain(e: OwnedRow): number {
  if (e.parts) return e.parts.reduce((n, p) => n + gain(p), 0)
  if (e.unitValueCents === null || e.pricedQuantity === 0) return 0
  return e.unitValueCents * e.pricedQuantity - e.paidCents
}

export function gainPct(e: OwnedRow): number | null {
  const parts = (e.parts ?? [e]).filter((p) => p.unitValueCents !== null && p.pricedQuantity > 0)
  const paid = parts.reduce((n, p) => n + p.paidCents, 0)
  if (paid === 0) return null
  return pctChange(paid, paid + gain(e))
}

/** Change of one copy's value since the comparison date (about a month back). */
export function monthPct(e: CollectionEntry): number | null {
  return pctChange(e.unitValuePrevCents, e.unitValueCents)
}

/**
 * When you got the row's newest copy, for "Recently added". Ties go to the copy added later (higher id).
 */
export function lastAdded(e: CollectionEntry): { day: string; id: number } {
  let best = { day: '', id: 0 }
  for (const c of e.copies) {
    const day = c.acquiredOn
    if (day > best.day || (day === best.day && c.id > best.id)) best = { day, id: c.id }
  }
  return best
}

/**
 * Narrows a row to the copies bought within the date range and recomputes its quantity, value and paid.
 * Returns null when no copies are left.
 */
function withinDates(e: CollectionEntry, from: string, to: string): CollectionEntry | null {
  if (!from && !to) return e
  const copies = e.copies.filter((c) => (!from || c.acquiredOn >= from) && (!to || c.acquiredOn <= to))
  if (copies.length === 0) return null
  if (copies.length === e.copies.length) return e
  const quantity = copies.reduce((n, c) => n + c.quantity, 0)
  const priced = copies.filter((c) => c.unitPriceCents !== null)
  return {
    ...e,
    copies,
    quantity,
    itemIds: copies.map((c) => c.id),
    valueCents: e.unitValueCents === null ? null : e.unitValueCents * quantity,
    paidCents: priced.reduce((n, c) => n + c.unitPriceCents! * c.quantity, 0),
    pricedQuantity: priced.reduce((n, c) => n + c.quantity, 0),
  }
}

/** `matches`: the product ids the search query matched, or null when there is no query (keep every row). */
export function applyFilter(entries: CollectionEntry[], f: CollectionFilter, matches: Set<number> | null = null): CollectionEntry[] {
  const out: CollectionEntry[] = []
  for (const original of entries) {
    if (matches && !matches.has(original.card.idProduct)) continue
    const e = withinDates(original, f.boughtFrom, f.boughtTo)
    if (!e) continue
    if (f.finish === 'foil' && !e.foil) continue
    if (f.finish === 'nonfoil' && e.foil) continue
    if (f.gain !== 'all') {
      if (e.pricedQuantity === 0 || e.unitValueCents === null) continue
      const g = gain(e)
      if (f.gain === 'up' ? g <= 0 : g >= 0) continue
    }
    out.push(e)
  }
  return out
}

