/** Prices over time and the market's biggest moves. All money is euro cents. What a price means: Core/catalog/sql/views.sql. */
import type { Era, MoversView, PricePoint } from '../api/types'
import { summaries } from './catalog'
import { first, query } from './db'

/** A foil copy is worth the foil value; when a finish has no value, the other one's (foil-only printings have no other). */
export const copyValue = (value: number | null, valueFoil: number | null, foil: boolean) => (foil ? valueFoil ?? value : value ?? valueFoil)
export const copyValueSql = (foil: string, value: string, valueFoil: string) => `IIF(${foil}, COALESCE(${valueFoil}, ${value}), COALESCE(${value}, ${valueFoil}))`

const daysBefore = (date: string, days: number) => new Date(Date.parse(date) - days * 86_400_000).toISOString().slice(0, 10)

/**
 * The newest price guide and the one a change is measured from: a month back for your cards, a week for the market, or
 * the oldest there is. "" when there are none.
 */
export async function dates(window: 'month' | 'week'): Promise<{ latest: string; previous: string }> {
  if (window === 'month') {
    const known = await query<{ key: string; value: string }>("SELECT key, value FROM app_state WHERE key IN ('prices.latest', 'prices.previous')")
    const get = (key: string) => known.find((k) => k.key === key)?.value ?? ''
    return { latest: get('prices.latest'), previous: get('prices.previous') }
  }
  const guides = (await query<{ date: string }>('SELECT guide_date AS date FROM price_snapshot ORDER BY guide_date')).map((g) => g.date)
  const latest = guides.at(-1) ?? ''
  return { latest, previous: guides.findLast((g) => g <= daysBefore(latest, 7)) ?? guides[0] ?? '' }
}

const FIELDS = ['low', 'trend', 'avg', 'avg1', 'avg7', 'avg30', 'lowFoil', 'trendFoil', 'avgFoil', 'avg1Foil', 'avg7Foil', 'avg30Foil'] as const

export async function history(idProduct: number, days = 0): Promise<PricePoint[]> {
  const latest = (await first<{ date: string | null }>('SELECT MAX(guide_date) AS date FROM price_snapshot'))?.date
  const known = await query<PricePoint>(`
    SELECT guide_date AS date, low, trend, avg, avg1, avg7, avg30, low_foil, trend_foil, avg_foil, avg1_foil, avg7_foil, avg30_foil
    FROM product_price WHERE id_product = :id AND guide_date >= :from ORDER BY guide_date`,
  { id: idProduct, from: days > 0 && latest ? daysBefore(latest, days) : '' })
  return fillGaps(known, FIELDS)
}

/** Every day between the first and last known one. A missing day gets, per field, the straight line between its neighbours. */
export function fillGaps<K extends string, T extends { date: string } & Record<K, number | null>>(known: T[], fields: readonly K[]): (T & { estimated: boolean })[] {
  const out: (T & { estimated: boolean })[] = []
  known.forEach((a, i) => {
    out.push({ ...a, estimated: false })
    const b = known[i + 1]
    const gap = b ? Math.round((Date.parse(b.date) - Date.parse(a.date)) / 86_400_000) : 0
    for (let d = 1; d < gap; d++) {
      const between = fields.map((f) => {
        const from = a[f], to = b[f]
        return [f, from === null || to === null ? null : Math.round(from + ((to - from) * d) / gap)]
      })
      out.push({ ...a, ...Object.fromEntries(between), date: daysBefore(a.date, -d), estimated: true })
    }
  })
  return out
}

/** 8th Edition: the modern card frame, and the first set legal in Modern. */
const MODERN_START = '2003-07-28'
const ERAS: Record<Era, string> = { ALL: '1', MODERN: `p.released_at >= '${MODERN_START}'`, PRE_MODERN: `p.released_at < '${MODERN_START}'` }

export interface MoversAsked { minCents?: number; era?: Era; foil?: boolean; limit?: number }

/** The biggest changes in value over a week, leaving out cards worth less than minCents on either day. */
export async function movers(p: MoversAsked): Promise<MoversView> {
  const { latest, previous } = await dates('week')
  if (!latest || latest === previous) return { from: previous, to: latest, risers: [], fallers: [] }
  const value = p.foil ? 'value_foil' : 'value'
  const moves = (direction: 'ASC' | 'DESC') => query<{ idProduct: number; fromCents: number; toCents: number }>(`
    SELECT a.id_product, b.${value} AS from_cents, a.${value} AS to_cents
    FROM product_price a JOIN product_price b ON b.id_product = a.id_product AND b.guide_date = :from JOIN product p ON p.id_product = a.id_product
    WHERE a.guide_date = :to AND a.${value} >= :min AND b.${value} >= :min AND p.is_mtg = 1 AND p.hidden = 0 AND ${ERAS[p.era ?? 'ALL']}
    ORDER BY a.${value} * 1.0 / b.${value} ${direction}, a.id_product LIMIT :limit`,
  { from: previous, to: latest, min: p.minCents ?? 100, limit: p.limit ?? 24 })
  const [risers, fallers] = [await moves('DESC'), await moves('ASC')]
  const cards = await summaries([...risers, ...fallers].map((m) => m.idProduct))
  const view = (list: typeof risers) => list.flatMap((m) => {
    const card = cards.get(m.idProduct)
    return card ? [{ card, foil: !!p.foil, fromCents: m.fromCents, toCents: m.toCents, changePct: (100 * (m.toCents - m.fromCents)) / m.fromCents }] : []
  })
  return { from: previous, to: latest, risers: view(risers), fallers: view(fallers) }
}
