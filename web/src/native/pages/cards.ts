/** The Cards page: your cards, a collection, a list, or every card there is, searched and filtered. */
import { catalogueSort, groupByCard, gridSorters, ownedCounts, ownedSorters, sortFor, type CardsSort } from '../../lib/cardsView'
import { applyFilter, emptyFilter, gain, gainPct, monthPct, type OwnedRow } from '../../lib/collectionFilter'
import { isoDay } from '../../lib/format'
import * as catalog from '../../phone/catalog'
import * as collection from '../../phone/collection'
import { first, query } from '../../phone/db'
import { listed, listTile } from './lists'
import { ownedTile, tile, type Tile } from './tiles'

export type BoughtWhen = 'ANY' | 'LAST_30_DAYS' | 'LAST_90_DAYS' | 'THIS_YEAR' | 'LAST_YEAR'

/** What the Cards page's search field and filters say. */
export interface CardsAsked {
  /** Your cards, or every card there is. */
  mine: boolean
  /** Only the cards of this collection, or of this list. */
  collection?: number
  list?: number
  q: string
  /** Left out: the usual one for what is asked. */
  sort?: CardsSort
  reversed: boolean
  /** WUBRG letters, or C for colourless; a card must have all of them. */
  colors: string
  /** A card must have one of them. */
  types: string[]
  rarities: string[]
  minCents?: number
  maxCents?: number
  fromYear?: number
  toYear?: number
  finish: 'all' | 'nonfoil' | 'foil'
  gain: 'all' | 'up' | 'down'
  bought: BoughtWhen
  everyPrinting: boolean
  /** The table goes by the value of all copies, the pictures by that of one. */
  table: boolean
  /** How many of all cards; your own all come. */
  limit: number
}

export interface CardsFound {
  cards: Tile[]
  count: number
  /** The order they are in. */
  sort: CardsSort
}

const either = (field: string, values: string[]) => (values.length ? `(${values.map((v) => `${field}:${v}`).join(' | ')})` : '')
const range = (field: string, from: number | undefined, to: number | undefined) =>
  (from === undefined && to === undefined ? '' : `${field}:${from ?? ''}-${to ?? ''}`)

/** The filters as search text, before what was typed: a quote or bracket that isn't closed yet then can't swallow them. */
export function searchText(a: CardsAsked): string {
  return [
    a.colors && `c:${a.colors.toLowerCase()}`, either('t', a.types.map((t) => t.toLowerCase())), either('r', a.rarities),
    range('p', a.minCents && a.minCents / 100, a.maxCents && a.maxCents / 100), range('y', a.fromYear, a.toYear), a.q.trim() && `(${a.q.trim()}`,
  ].filter(Boolean).join(' ')
}

function boughtBetween(when: BoughtWhen, today = new Date()): { boughtFrom: string; boughtTo: string } {
  const year = today.getFullYear(), daysAgo = (n: number) => isoDay(new Date(today.getTime() - n * 86_400_000))
  switch (when) {
    case 'ANY': return { boughtFrom: '', boughtTo: '' }
    case 'LAST_30_DAYS': return { boughtFrom: daysAgo(30), boughtTo: '' }
    case 'LAST_90_DAYS': return { boughtFrom: daysAgo(90), boughtTo: '' }
    case 'THIS_YEAR': return { boughtFrom: `${year}-01-01`, boughtTo: '' }
    case 'LAST_YEAR': return { boughtFrom: `${year - 1}-01-01`, boughtTo: `${year - 1}-12-31` }
  }
}

export async function cards(a: CardsAsked): Promise<CardsFound> {
  const q = searchText(a), onList = a.list === undefined ? undefined : await listed(a.list)
  const sort = onList && !a.sort ? 'added' : sortFor(a.sort, a.mine || !!onList, a.q)
  const all = onList?.map((l) => l.entry) ?? await collection.entries(a.collection)
  if (!a.mine && !onList) {
    const found = await catalog.search({ q, unique: !a.everyPrinting, sort: a.reversed && sort === 'value' ? 'PRICE_ASC' : catalogueSort(sort), limit: a.limit })
    const owned = ownedCounts(all)
    return { cards: found.cards.map((c) => tile(c, false, owned.of(c, !a.everyPrinting))), count: found.count, sort }
  }
  const matches = q ? await catalog.ownedMatches(q, onList && all.map((e) => e.card.idProduct)) : null
  const rows: OwnedRow[] = applyFilter(all, { ...emptyFilter, finish: a.finish, gain: a.gain, ...boughtBetween(a.bought) }, matches && new Set(matches.ids))
  const shown = (a.everyPrinting || onList ? rows : groupByCard(rows, new Set(matches?.preferred))).sort((!a.table && gridSorters[sort]) || ownedSorters[sort])
  if (a.reversed) {
    const known = { change: monthPct, gain, gainPct }[sort as string]
    shown.reverse()
    if (known) shown.sort((x, y) => Number(known(x) === null) - Number(known(y) === null))  // what isn't known stays last
  }
  const row = new Map(onList?.map((l) => [l.row.id, l.row]))
  return { cards: shown.map((e) => (onList ? listTile({ row: row.get(e.itemIds[0])!, entry: e }) : ownedTile(e))), count: shown.length, sort }
}

/** The cards of the same set, by number; the card itself is among them. */
export async function setOf(idProduct: number): Promise<Tile[]> {
  const me = await first<{ code: string | null; name: string | null }>('SELECT set_code AS code, set_name AS name FROM product WHERE id_product = :id', { id: idProduct })
  const rows = await query<{ idProduct: number; printing: string | null }>(`
    SELECT id_product, printing_id AS printing FROM product
    WHERE id_product IN (SELECT id_product FROM card_search WHERE ${me?.code ? 'set_code = :code' : 'set_name = :name'}) AND hidden = 0
    ORDER BY collector_number IS NULL, CAST(collector_number AS INTEGER), collector_number, id_product <> :id, finish IS NOT NULL, id_product`,
  { id: idProduct, ...(me?.code ? { code: me.code } : { name: me?.name }) })
  const shown = new Map<string, number>()  // one listing for each printing
  for (const r of rows) if (!shown.has(r.printing ?? `${r.idProduct}`)) shown.set(r.printing ?? `${r.idProduct}`, r.idProduct)
  const found = await catalog.summaries(shown.values()), owned = ownedCounts(await collection.entries())
  return [...shown.values()].flatMap((id) => { const c = found.get(id); return c ? [tile(c, false, owned.of(c, false))] : [] })
}
