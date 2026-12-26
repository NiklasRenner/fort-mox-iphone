/** What the native pages show, worked out here so that a page only has to draw it. Names of types are Swift names too. */
import type {
  CardDetail, CardSummary, CollectionEntry, CollectionItem, Deck, DeckCard, DeckSummary, Fraction, ScanCard, ScanFinish, ScanToAdd,
  ValuePoint,
} from '../api/types'
import { groupByCard, gridSorters, ownedCounts, ownedSorters, serverSort, sortFor, type CardsSort } from '../lib/cardsView'
import { applyFilter, emptyFilter, gain, gainPct, monthPct, type OwnedRow } from '../lib/collectionFilter'
import {
  averageManaValue, deckSize, deckTerm, formatLabel, frontName, grouped, groupValue, identityCost, manaCurve, ownership, problems, typeCounts,
  type GroupBy, type SortBy,
} from '../lib/deck'
import { isoDay, pctChange, plural } from '../lib/format'
import { formatRows, playable } from '../lib/formats'
import { linkMethodInfo } from '../lib/linkMethod'
import {
  cardmarketProduct, finishesOf, finishLabel, listingFor, ownedFirst, printingKey, samePrinting, tileFoilBadge, treatmentName,
} from '../lib/listings'
import { decide, defaultChoice, defaultRepeatChoice, findRepeats, repeatsToRemove, splitReady } from '../lib/scanImport'
import { finishesOf as scanFinishes } from '../lib/scanLabel'
import { copyValue, copyValuePrev, pricedFoilOnly } from '../lib/value'
import * as catalog from '../phone/catalog'
import * as collection from '../phone/collection'
import { first, query } from '../phone/db'
import * as decks from '../phone/decks'
import { cheapest, listLabel, listRows, place, places, type ListRow, type PlaceKind } from '../phone/places'
import { byIds, canBeCommander, finishList, listingKey, listings as sellers } from '../phone/printings'
import * as scans from '../phone/scans'

// ----- cards in a list -----

/** A card in a grid, a strip or a table. */
export interface Tile {
  /** different for the foil and the normal copy of a card */
  id: string
  idProduct: number
  foil: boolean
  name: string
  setName: string | null
  image: string | null
  imageBack: string | null
  art: string | null
  artist: string | null
  /** The foil to mark it with, e.g. "Surge foil". */
  foilName: string | null
  etched: boolean
  /** Why the picture may not be this very card, e.g. "Variant". */
  doubt: string | null
  /** Copies this tile stands for; 0 for a card you don't have. */
  copies: number
  /** What to move or remove for it: the numbers of your copies, or of rows of a list. */
  nos: number[]
  /** The value is that of the cheapest printing. */
  from: boolean
  /** Today's value of one copy, and its change over a month. */
  value: number | null
  changePct: Fraction | null
  /** For the table: "2× · CMM #410 · foil", the value of all copies, and what you paid and gained where that is known. */
  line: string
  total: number | null
  paid: number | null
  gain: number | null
}

/** "CMM #410" */
const setLabel = (c: CardSummary) => [c.setCode?.toUpperCase(), c.collectorNumber && `#${c.collectorNumber}`].filter(Boolean).join(' ')

function tile(card: CardSummary, foil: boolean, copies: number, extra: Partial<Tile> = {}): Tile {
  const value = copyValue(card, foil)
  return {
    id: `${card.idProduct}${foil ? ' foil' : ''}`, idProduct: card.idProduct, foil, name: frontName(card.name), setName: card.setName,
    image: card.imageNormal, imageBack: card.imageBack, art: card.imageArtCrop, artist: card.artist,
    foilName: card.finish === 'etched' ? finishLabel.etched : tileFoilBadge(card, foil), etched: card.finish === 'etched',
    doubt: linkMethodInfo[card.linkMethod]?.badge ?? null, copies, nos: [], from: false, value, changePct: pctChange(copyValuePrev(card, foil), value),
    line: [setLabel(card), card.rarity, card.releasedAt?.slice(0, 4)].filter(Boolean).join(' · '), total: value, paid: null, gain: null, ...extra,
  }
}

const ownedTile = (e: OwnedRow): Tile => tile(e.card, e.cardFoil ?? e.foil, e.quantity, {
  line: [e.quantity > 1 && `${e.quantity}×`, e.parts ? `${e.parts.length} printings` : setLabel(e.card), e.foil && 'foil'].filter(Boolean).join(' · '),
  nos: e.copies.flatMap((c) => c.nos), total: e.valueCents, ...(e.pricedQuantity > 0 && { paid: e.paidCents, gain: gain(e) }),
})

/** A card you looked at. */
export interface CardSeen { idProduct: number; foil: boolean }

/** These cards as they are now, in the same order. Ones that no longer exist are left out. */
export async function tiles(seen: CardSeen[]): Promise<Tile[]> {
  if (!seen.length) return []
  const found = await catalog.summaries(seen.map((s) => s.idProduct)), owned = ownedCounts(await collection.entries())
  return seen.flatMap(({ idProduct, foil }) => { const c = found.get(idProduct); return c ? [tile(c, foil, owned.of(c, foil))] : [] })
}

// ----- Home -----

/** A collection or a list, with the cards that came last. */
export interface Shelf {
  id: number
  name: string
  cards: number
  valueCents: number
  /** null for a list, and while there is nothing to compare with. */
  changeCents: number | null
  tiles: Tile[]
}

export interface HomeView {
  cards: number
  valueCents: number
  /** Change of today's cards since a day about a month ago, or the first day with prices; null while there is nothing to compare with. */
  changeCents: number | null
  since: string | null
  history: ValuePoint[]
  collections: Shelf[]
  lists: Shelf[]
}

const ON_A_SHELF = 12

type Worth = Awaited<ReturnType<typeof collection.summary>>
const sinceWhen = (s: Worth) => (s.previousPriceDate && s.previousPriceDate !== s.priceDate ? s.previousPriceDate : null)
const changeOf = (s: Worth) => (sinceWhen(s) ? s.valueCents - s.valuePrevCents : null)

export async function home(): Promise<HomeView> {
  const [{ all, of }, history, known, onLists] = await Promise.all([collection.entriesByCollection(), collection.valueHistory(), places(), listed()])
  const s = await collection.summary(all)
  const newest = (rows: OwnedRow[]) => [...rows].sort(ownedSorters.added).slice(0, ON_A_SHELF)
  return {
    cards: s.cards, valueCents: s.valueCents, changeCents: changeOf(s), since: sinceWhen(s), history,
    collections: await Promise.all(known.filter((p) => p.kind === 'collection').map(async ({ id, name }) => {
      const its = of.get(id) ?? [], sum = await collection.summary(its)
      return { id, name, cards: sum.cards, valueCents: sum.valueCents, changeCents: changeOf(sum), tiles: newest(its).map(ownedTile) }
    })),
    lists: known.filter((p) => p.kind === 'list').map(({ id, name, cards }) => {
      const its = onLists.filter((l) => l.row.listId === id)
      return { id, name, cards, valueCents: total(its), changeCents: null, tiles: newest(its.map((l) => l.entry)).map((e) => listTile(its.find((l) => l.entry === e)!)) }
    }),
  }
}

// ----- lists -----

/** A row of a list, and as if you owned it, so that it can be sorted and filtered like your cards. */
interface Listed { row: ListRow; entry: CollectionEntry }

async function listed(list?: number): Promise<Listed[]> {
  const rows = await listRows(list), ids = rows.map((r) => r.idProduct)
  const [cards, low] = await Promise.all([catalog.summaries(ids), cheapest(rows.filter((r) => r.anyPrinting).map((r) => r.idProduct))])
  return rows.flatMap((row) => {
    const card = cards.get(row.idProduct)
    if (!card) return []
    const price = row.anyPrinting ? low.get(row.idProduct) ?? card : card
    const foil = row.finish === 'foil' || row.finish === 'etched'
    const value = row.finish !== 'any' ? copyValue(price, foil)
      : row.anyPrinting && price.value !== null && price.valueFoil !== null ? Math.min(price.value, price.valueFoil) : copyValue(price, false)
    return [{ row, entry: {
      card, foil, quantity: row.quantity, unitValueCents: value, valueCents: value === null ? null : value * row.quantity, paidCents: 0, pricedQuantity: 0,
      unitValuePrevCents: row.anyPrinting ? null : copyValuePrev(card, foil), itemIds: [row.id],
      copies: [{ id: row.id, quantity: row.quantity, unitPriceCents: null, acquiredOn: row.addedAt.slice(0, 10), addedAt: row.addedAt, nos: [row.id] }],
    } }]
  })
}

const total = (list: Listed[]) => list.reduce((sum, l) => sum + (l.entry.valueCents ?? 0), 0)

const listTile = ({ row, entry: e }: Listed): Tile => tile(e.card, e.foil, e.quantity, {
  id: `row ${row.id}`, nos: [row.id], from: row.anyPrinting && e.unitValueCents !== null, value: e.unitValueCents, total: e.valueCents,
  ...(row.anyPrinting && { setName: 'Any printing', changePct: null, doubt: null }), ...(!e.foil && { foilName: null }),
  line: [row.quantity > 1 && `${row.quantity}×`, row.anyPrinting ? 'Any printing' : setLabel(e.card), listLabel(row)?.toLowerCase()].filter(Boolean).join(' · '),
})

/** The top of the page of a collection or list. */
export interface PlaceView {
  id: number
  name: string
  cards: number
  valueCents: number
  changeCents: number | null
  /** Empty for a list. */
  history: ValuePoint[]
  art: string | null
  artist: string | null
}

export async function placeView(kind: PlaceKind, id: number): Promise<PlaceView> {
  const { name, cover } = await place(kind, id)
  const picture = cover === null ? undefined : (await catalog.summaries([cover])).get(cover)
  const art = { art: picture?.imageArtCrop ?? null, artist: picture?.artist ?? null }
  if (kind !== 'collection') {
    const its = await listed(id)
    return { id, name, cards: its.reduce((n, l) => n + l.row.quantity, 0), valueCents: total(its), changeCents: null, history: [], ...art }
  }
  const [s, history] = await Promise.all([collection.entries(id).then(collection.summary), collection.valueHistory(id)])
  return { id, name, cards: s.cards, valueCents: s.valueCents, changeCents: changeOf(s), history, ...art }
}

// ----- Cards -----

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
  const sort = onList && !a.sort ? 'added' : sortFor(a.sort ?? null, a.mine || !!onList, a.q)
  const all = onList?.map((l) => l.entry) ?? await collection.entries(a.collection)
  if (!a.mine && !onList) {
    const found = await catalog.search({ q, unique: !a.everyPrinting, sort: a.reversed && sort === 'value' ? 'PRICE_ASC' : serverSort(sort), limit: a.limit })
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

// ----- a card -----

export interface CardFace { type: string; stats: string | null }
export interface LegalFormat { name: string; gameChanger: boolean }

/** Cardmarket's prices of one finish of a card. */
export interface FinishPrices {
  foil: boolean
  /** The listing that sells it, for Rules.history. */
  idProduct: number
  trend: number | null
  low: number | null
  avg7: number | null
  /** What you paid for a copy on average. */
  paid: number | null
}

export interface OtherPrinting { tile: Tile; current: boolean }

/** One of the listings Cardmarket has for this very printing, one for each finish. */
export interface FinishListing { idProduct: number; name: string; trend: number | null; low: number | null; current: boolean; address: string }

/** Where some copies of a card are, in any printing: ones that are the same, in one collection, list or part of a deck. */
export interface CopyRow {
  /** For Rules.removeCards. */
  nos: number[]
  /** The collection, list or deck. */
  placeId: number
  place: string
  quantity: number
  /** "CMM #410 · Foil · NM" */
  line: string
  image: string | null
  value: number | null
  /** For the copies whose price you know. */
  gain: number | null
}

export interface CardView {
  idProduct: number
  name: string
  /** The other name a crossover printing carries. */
  printedAs: string | null
  setName: string | null
  /** Finds the set's cards. */
  setQuery: string | null
  /** "#32", "Mythic", "2026" */
  facts: string[]
  treatment: string | null
  image: string | null
  back: string | null
  art: string | null
  artist: string | null
  manaCost: string | null
  faces: CardFace[]
  text: string | null
  flavor: string | null
  tags: string[]
  /** null: not known */
  legal: LegalFormat[] | null
  scryfall: string | null
  cardmarket: string
  /** How sure it is that the picture shows this very card. */
  match: CardMatch | null
  prices: FinishPrices[]
  /** Foil first, because that is what you have or all there is. */
  foilFirst: boolean
  printings: OtherPrinting[]
  ownedPrintings: number
  listings: FinishListing[]
  inCollections: CopyRow[]
  onLists: CopyRow[]
  inDecks: CopyRow[]
  finishes: ScanFinish[]
}

export interface CardMatch { sure: boolean; pinned: boolean; name: string; why: string }

export async function cardView(idProduct: number): Promise<CardView> {
  const d = await catalog.card(idProduct)
  const { card, details, listings, owned } = d
  const comesIn = finishesOf(card, details.finishes)
  const foiled = listingFor(card, listings, true), info = linkMethodInfo[card.linkMethod] ?? linkMethodInfo.NONE
  const legal = formatRows(details.legalities, details.gameChanger === 1, card.name)
  const has = (p: CardSummary) => d.ownedPrintings[printingKey(p)] ?? 0
  const stats = details.stats?.split(' // ') ?? []
  return {
    idProduct, name: card.name, printedAs: details.flavorName ?? null, setName: card.setName ?? card.setCode,
    setQuery: card.setCode ? `s:${card.setCode}` : card.setName && `s="${card.setName}"`,
    facts: [card.collectorNumber && `#${card.collectorNumber}`, card.rarity && card.rarity[0].toUpperCase() + card.rarity.slice(1), card.releasedAt?.slice(0, 4)]
      .filter((f): f is string => !!f),
    treatment: treatmentName(foiled), image: details.imageLarge ?? card.imageNormal,
    back: details.imageBack ?? (card.imageNormal ? details.cardBack ?? null : null), art: card.imageArtCrop, artist: details.artist ?? card.artist,
    manaCost: details.manaCost || null, faces: (details.typeLine ?? '').split(' // ').filter(Boolean).map((type, i) => ({ type, stats: statsOf(type, stats[i]) })),
    text: details.oracleText || null, flavor: details.flavorText || null, tags: d.tags,
    legal: legal.length ? legal.filter((r) => playable(r.legality)).map((r) => ({
      name: r.label + ({ restricted: ' (restricted)', commanderBan: ' (banned commander)', companionBan: ' (banned companion)' }[r.legality as string] ?? ''),
      gameChanger: r.legality === 'gameChanger',
    })) : null,
    scryfall: details.scryfallUri ?? null, cardmarket: cardmarketProduct(idProduct),
    match: card.linkMethod === 'WITHDRAWN' ? null
      : { sure: card.linkCertain, pinned: card.linkMethod === 'MANUAL', name: info.label, why: card.linkNote ?? info.explain },
    prices: [...(comesIn.normal ? [false] : []), ...(comesIn.foil ? [true] : [])].map((foil) => pricesOf(d, foil)),
    foilFirst: comesIn.foil && (owned.length > 0 ? owned.every((o) => o.foil) : pricedFoilOnly(card)),
    printings: ownedFirst(d.printings, d.ownedPrintings).map((p) => ({ tile: tile(p, false, has(p)), current: samePrinting(p, card) })),
    ownedPrintings: d.printings.filter((p) => has(p) > 0).length,
    listings: listings.length < 2 ? [] : listings.map((l) => {
      const foil = (l.finish !== null && l.finish !== 'nonfoil') || pricedFoilOnly(l)
      return {
        idProduct: l.idProduct, name: l.finish ? finishLabel[l.finish] ?? l.finish : 'All finishes', trend: foil ? l.trendFoil : l.trend,
        low: foil ? l.lowFoil : l.low, current: l.idProduct === idProduct, address: cardmarketProduct(l.idProduct),
      }
    }),
    ...(await whereItIs(card, owned)),
    finishes: [...(comesIn.normal ? ['nonfoil' as const] : []), ...(comesIn.foil ? ['foil' as const] : [])],
  }
}

/** Power and toughness speak for themselves, a lone number doesn't. */
const statsOf = (type: string, stats: string | undefined) =>
  (!stats ? null : stats.includes('/') ? stats : /Planeswalker/.test(type) ? `Loyalty ${stats}` : /Battle/.test(type) ? `Defense ${stats}` : stats)

function pricesOf({ card, listings, owned }: CardDetail, foil: boolean): FinishPrices {
  const l = listingFor(card, listings, foil), paid = owned.filter((o) => o.foil === foil && o.unitPriceCents !== null)
  const copies = paid.reduce((n, o) => n + o.quantity, 0)
  return {
    foil, idProduct: l.idProduct, trend: foil ? l.trendFoil : l.trend, low: foil ? l.lowFoil : l.low, avg7: foil ? l.avg7Foil : l.avg7,
    paid: copies ? Math.round(paid.reduce((sum, o) => sum + o.unitPriceCents! * o.quantity, 0) / copies) : null,
  }
}

const boardName: Record<string, string> = { commander: 'Commander', main: 'Main deck', maybe: 'Maybe' }

/** The copies of a card in any printing, this one first. */
async function whereItIs(card: CardSummary, owned: CollectionItem[]): Promise<Pick<CardView, 'inCollections' | 'onLists' | 'inDecks'>> {
  const [mine, wanted, known] = await Promise.all([card.oracleId ? collection.itemsForCard(card.oracleId) : owned, listed(), places()])
  const inDecks = card.oracleId ? await query<{ id: number; deckId: number; board: string; scryfallId: string; finish: ScanFinish; quantity: number }>(`
    SELECT dc.id, dc.deck_id, dc.board, dc.scryfall_id, dc.finish, dc.quantity FROM deck_card dc JOIN scryfall_card sc ON sc.id = dc.scryfall_id
    WHERE sc.oracle_id = :oracle ORDER BY dc.id`, { oracle: card.oracleId }) : []
  const [cards, printings, selling] = await Promise.all([
    catalog.summaries(mine.map((i) => i.idProduct)), byIds(inDecks.map((c) => c.scryfallId)), sellers(inDecks.map((c) => ({ printingId: c.scryfallId, finish: c.finish }))),
  ])
  const prices = await catalog.summaries(selling.values())
  const name = (kind: PlaceKind, id: number) => known.find((p) => p.kind === kind && p.id === id)?.name ?? ''
  const line = (...parts: (string | null | undefined | false)[]) => parts.filter(Boolean).join(' · ')
  const other = (c: CardSummary) => !samePrinting(c, card) && setLabel(c)
  const thisFirst = (c: CardSummary) => Number(!samePrinting(c, card))

  const same = Map.groupBy(mine.filter((i) => cards.has(i.idProduct)), (i) => [i.collectionId, i.idProduct, i.foil, i.condition].join(' '))
  const collections = [...same.values()].map((its) => {
    const [i] = its, c = cards.get(i.idProduct)!, each = copyValue(c, i.foil), quantity = its.reduce((n, x) => n + x.quantity, 0)
    const priced = its.filter((x) => x.unitPriceCents !== null)
    return { first: thisFirst(c), row: {
      nos: its.flatMap((x) => x.nos), placeId: i.collectionId, place: name('collection', i.collectionId), quantity, image: c.imageNormal,
      line: line(other(c), i.foil ? 'Foil' : 'Normal', i.condition), value: each === null ? null : each * quantity,
      gain: each === null || !priced.length ? null : priced.reduce((sum, x) => sum + (each - x.unitPriceCents!) * x.quantity, 0),
    } }
  })
  return {
    inCollections: collections.sort((a, b) => a.first - b.first || a.row.placeId - b.row.placeId).map((x) => x.row),
    onLists: wanted.filter(({ entry: { card: c } }) => (card.oracleId ? c.oracleId === card.oracleId : c.idProduct === card.idProduct)).map(({ row, entry }) => ({
      nos: [row.id], placeId: row.listId, place: name('list', row.listId), quantity: row.quantity, image: entry.card.imageNormal,
      line: line(row.anyPrinting ? 'Any printing' : other(entry.card), listLabel(row)) || 'Any finish', value: entry.valueCents, gain: null,
    })),
    inDecks: inDecks.map((c) => {
      const p = printings.get(c.scryfallId), price = prices.get(selling.get(listingKey(c.scryfallId, c.finish)) ?? -1)
      const each = price ? copyValue(price, c.finish !== 'nonfoil') : null
      return {
        nos: [c.id], placeId: c.deckId, place: name('deck', c.deckId), quantity: c.quantity, image: p?.imageNormal ?? null,
        line: line(c.scryfallId !== card.printingId && p && `${p.setCode.toUpperCase()} #${p.collectorNumber}`, boardName[c.board], c.finish !== 'nonfoil' && 'Foil'),
        value: each === null ? null : each * c.quantity, gain: null,
      }
    }),
  }
}

// ----- adding a card -----

export interface FinishChoice { finish: ScanFinish; idProduct: number; value: number | null }
/** A printing you can add, by one of its listings. */
export interface PrintingChoice { idProduct: number; label: string; setName: string | null; image: string | null; finishes: FinishChoice[] }

/** What the add sheet needs of a card. */
export interface AddView {
  name: string
  manaCost: string | null
  /** The one asked for is first. */
  printings: PrintingChoice[]
  /** Of any printing. */
  cheapest: number | null
  canBeCommander: boolean
}

export async function addView(idProduct: number): Promise<AddView> {
  const { card, printings, details } = await catalog.card(idProduct)
  const all = [card, ...printings.filter((p) => !samePrinting(p, card))]
  const known = await byIds(all.flatMap((c) => c.printingId ?? []))
  const comesIn = (c: CardSummary): ScanFinish[] => {
    const list = c.printingId && known.has(c.printingId) ? finishList(known.get(c.printingId)!) : [], from = finishesOf(c)
    return list.length ? list : [...(from.normal ? ['nonfoil' as const] : []), ...(from.foil ? ['foil' as const] : [])]
  }
  const selling = await sellers(all.flatMap((c) => (c.printingId ? comesIn(c).map((finish) => ({ printingId: c.printingId!, finish })) : [])))
  const prices = await catalog.summaries(selling.values())
  const choices = all.map((c): PrintingChoice => ({
    idProduct: c.idProduct, label: setLabel(c) || (c.setName ?? 'Unknown set'), setName: c.setName, image: c.imageNormal,
    finishes: comesIn(c).map((finish) => {
      const sold = prices.get((c.printingId && selling.get(listingKey(c.printingId, finish))) || c.idProduct) ?? c
      return { finish, idProduct: sold.idProduct, value: copyValue(sold, finish !== 'nonfoil') }
    }),
  }))
  const values = choices.flatMap((c) => c.finishes.flatMap((f) => f.value ?? []))
  return {
    name: frontName(card.name), manaCost: details.manaCost || null, printings: choices, cheapest: values.length ? Math.min(...values) : null,
    canBeCommander: !!card.printingId && known.has(card.printingId) && canBeCommander(known.get(card.printingId)!),
  }
}

// ----- decks -----

export interface DeckTile {
  id: number
  name: string
  art: string | null
  /** Mana symbols, "{W}{B}". */
  colors: string | null
  /** The commanders, or else the format. */
  about: string
  /** "87/100 cards" */
  cards: string
  valueCents: number
  ownedPct: number
  updatedAt: string
}

export async function deckTiles(): Promise<DeckTile[]> {
  return (await decks.decks()).map(({ deck, summary: s }) => ({
    id: deck.id, name: deck.name, art: s.commanderArt, colors: identityCost(s.colorIdentity), about: s.commanders.map(frontName).join(' & ') || formatLabel(deck.format),
    cards: deckSize(deck.format) ? `${s.cards}/${deckSize(deck.format)} cards` : plural(s.cards, 'card'), valueCents: s.valueCents,
    ownedPct: s.cards ? Math.round((100 * s.ownedCards) / s.cards) : 0, updatedAt: deck.updatedAt,
  }))
}

export interface DeckRow { id: number; card: DeckCard; name: string; cost: string | null; valueCents: number | null; problems: string[] }
export interface DeckSection { name: string; count: number; valueCents: number; rows: DeckRow[] }
/** `withBacks` also counts cards whose other face has the type. */
export interface TypeBar { name: string; count: number; withBacks: number }

export interface DeckPage {
  deck: Deck
  formatName: string
  summary: DeckSummary
  /** How many cards it should have, when that is fixed. */
  size: number | null
  colors: string | null
  commanders: string
  averageMana: Fraction | null
  sections: DeckSection[]
  /** Cards for each mana value, the last one 7 and up. */
  curve: number[]
  types: TypeBar[]
  /** Of the commander and main deck: how many cards, and how many of those you own. */
  cards: number
  ownAnyPrinting: number
  ownThisPrinting: number
  /** Cards you don't have, dearest first. */
  missing: DeckRow[]
  /** Finds them. */
  missingQuery: string
}

/** `q`: only the cards that this search finds; the counts are still of the whole deck. */
export async function deckPage(id: number, by: GroupBy, sort: SortBy, q = ''): Promise<DeckPage> {
  const { deck, summary, cards } = await decks.deck(id)
  const row = (card: DeckCard): DeckRow => ({
    id: card.id, card, name: frontName(card.name), cost: card.manaCost?.split(' // ')[0] || null,
    valueCents: card.unitValueCents === null ? null : card.unitValueCents * card.quantity, problems: problems(card, deck.format),
  })
  const own = ownership(cards)
  const found = q.trim() ? new Set((await catalog.ownedMatches(q, cards.flatMap((c) => c.idProduct ?? []))).ids) : null
  return {
    deck, formatName: formatLabel(deck.format), summary, size: deckSize(deck.format), colors: identityCost(summary.colorIdentity),
    commanders: summary.commanders.map(frontName).join(' & '), averageMana: averageManaValue(cards),
    sections: grouped(found ? cards.filter((c) => c.idProduct !== null && found.has(c.idProduct)) : cards, by, sort).map((g) => ({ name: g.group, count: g.count, valueCents: groupValue(g.cards), rows: g.cards.map(row) })),
    curve: manaCurve(cards), types: typeCounts(cards).map(({ group, count, withBacks }) => ({ name: group, count, withBacks })),
    cards: own.cards, ownAnyPrinting: own.anyPrinting, ownThisPrinting: own.exactPrinting,
    missing: cards.filter((c) => c.board !== 'maybe' && c.owned === 0).map(row).sort((a, b) => (b.valueCents ?? 0) - (a.valueCents ?? 0)),
    missingQuery: `${deckTerm(deck)} !is:ownedcard`,
  }
}

/** A card you could add to a deck. */
export interface DeckFind { tile: Tile; cost: string | null; inDeck: number }
export interface DeckFinds { cards: DeckFind[]; count: number }

export async function deckFinds(deck: number, asked: CardsAsked): Promise<DeckFinds> {
  const { cards: tiles, count } = await cards(asked), ids = tiles.map((t) => t.idProduct)
  const known = new Map((await query<{ id: number; manaCost: string | null; copies: number }>(`
    SELECT p.id_product AS id, sc.mana_cost, (
      SELECT COALESCE(SUM(dc.quantity), 0) FROM deck_card dc JOIN scryfall_card c ON c.id = dc.scryfall_id
      WHERE dc.deck_id = :deck AND dc.board <> 'maybe' AND c.oracle_id = p.oracle_id) AS copies
    FROM product p LEFT JOIN scryfall_card sc ON sc.id = p.scryfall_id WHERE p.id_product IN (SELECT value FROM json_each(:ids))`, { deck, ids })).map((k) => [k.id, k]))
  return { count, cards: tiles.map((tile) => ({ tile, cost: known.get(tile.idProduct)?.manaCost?.split(' // ')[0] || null, inDeck: known.get(tile.idProduct)?.copies ?? 0 })) }
}

// ----- the scanner -----

export interface ScannedCard {
  id: number
  /** The photo's name. */
  uuid: string
  /** Still being recognised. */
  reading: boolean
  name: string | null
  /** "HOC 32" */
  printing: string | null
  image: string | null
  finish: ScanFinish | null
  finishes: ScanFinish[]
  valueCents: number | null
  /** Why it can't be added yet. */
  problem: string | null
  /** The printings it could be, when the scanner couldn't tell. */
  versions: ScanCard[]
}

export interface Scanned {
  /** Newest first. */
  cards: ScannedCard[]
  valueCents: number
  /** How many can be added now. */
  ready: number
}

export async function scanned(): Promise<Scanned> {
  const [known, reading] = await Promise.all([scans.scansToAdd(), query<{ id: number; uuid: string }>("SELECT id, uuid FROM scan WHERE state = 'new'")])
  const prices = await catalog.summaries(known.flatMap((e) => e.idProduct ?? []))
  const card = (e: ScanToAdd): ScannedCard => {
    const price = e.idProduct === null ? undefined : prices.get(e.idProduct)
    return {
      id: e.photo.id, uuid: e.photo.uuid, reading: false, name: e.photo.name && frontName(e.photo.name),
      printing: e.photo.setCode && `${e.photo.setCode.toUpperCase()} ${e.photo.collectorNumber}`, image: e.photo.imageNormal, finish: e.finish,
      finishes: e.photo.printingId ? scanFinishes(e.photo) : [], valueCents: price ? copyValue(price, e.foil) : null, problem: e.problem,
      versions: e.versions.length > 1 ? e.versions : [],
    }
  }
  const all = [...known.map(card), ...reading.map(({ id, uuid }): ScannedCard => ({
    id, uuid, reading: true, name: null, printing: null, image: null, finish: null, finishes: [], valueCents: null, problem: null, versions: [],
  }))].sort((a, b) => b.id - a.id)
  return { cards: all, valueCents: all.reduce((sum, c) => sum + (c.valueCents ?? 0), 0), ready: known.filter((e) => !e.problem).length }
}

/** What happens to each scan, for Rules.acceptScans. */
export interface ScanPlan { add: number[]; skip: number[]; remove: number[] }

/**
 * Without a yes, a card that was scanned twice in a row counts once, and one you already have isn't added again unless
 * more copies were scanned than you have.
 */
export async function scanPlan(chosen: number[], repeatsToo: boolean, ownedToo: boolean): Promise<ScanPlan> {
  const list = (await scans.scansToAdd()).filter((e) => chosen.includes(e.photo.id))
  const remove = repeatsToo ? [] : repeatsToRemove(findRepeats(list), defaultRepeatChoice)
  const { fresh, duplicates } = splitReady(list.filter((e) => !remove.includes(e.photo.id)))
  return { ...decide(fresh, duplicates, ownedToo ? () => 'all' : defaultChoice), remove }
}

