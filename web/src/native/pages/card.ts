/** The page of one card. */
import type { CardDetail, CardFace, CardSummary, CollectionItem, Finish } from '../../api/types'
import { finishName, isFoil } from '../../lib/finish'
import { formatRows, playable } from '../../lib/formats'
import { linkMethodInfo } from '../../lib/linkMethod'
import { cardmarketProduct, finishesOf, listingFor, ownedFirst, printingKey, samePrinting, treatmentName } from '../../lib/listings'
import { copyValue, pricedFoilOnly } from '../../lib/value'
import * as catalog from '../../phone/catalog'
import * as collection from '../../phone/collection'
import { query } from '../../phone/db'
import { listLabel, places, type PlaceKind } from '../../phone/places'
import { byIds, listingKey, listings as sellers } from '../../phone/printings'
import { listed } from './lists'
import { setLabel, tile, type Tile } from './tiles'

/** One thing a card can be: all of an ordinary card, a half of a split card, the spell of an adventure. */
export interface CardPart {
  /** Its name, when that isn't the title of its side. */
  heading: string | null
  manaCost: string | null
  type: string
  stats: string | null
  text: string | null
  flavor: string | null
}

/** What there is to read on one side of a card. */
export interface CardSide {
  title: string
  /** The other name a crossover printing carries. */
  printedAs: string | null
  parts: CardPart[]
}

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
  /** Two when its back is a card too, else one, also when that holds several parts. */
  sides: CardSide[]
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
  finishes: Finish[]
}

export interface CardMatch { sure: boolean; pinned: boolean; name: string; why: string }

export async function cardView(idProduct: number): Promise<CardView> {
  const d = await catalog.card(idProduct)
  const { card, details, listings, owned } = d
  const comesIn = finishesOf(card, details.finishes)
  const foiled = listingFor(card, listings, true), info = linkMethodInfo[card.linkMethod] ?? linkMethodInfo.NONE
  const legal = formatRows(details.legalities, details.gameChanger === 1, card.name)
  const has = (p: CardSummary) => d.ownedPrintings[printingKey(p)] ?? 0
  return {
    idProduct, name: card.name, setName: card.setName ?? card.setCode,
    setQuery: card.setCode ? `s:${card.setCode}` : card.setName && `s="${card.setName}"`,
    facts: [card.collectorNumber && `#${card.collectorNumber}`, card.rarity && card.rarity[0].toUpperCase() + card.rarity.slice(1), card.releasedAt?.slice(0, 4)]
      .filter((f): f is string => !!f),
    treatment: treatmentName(foiled), image: details.imageLarge ?? card.imageNormal,
    back: details.imageBack ?? (card.imageNormal ? details.cardBack ?? null : null), art: card.imageArtCrop, artist: details.artist ?? card.artist,
    sides: sidesOf(d), tags: d.tags,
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
      const foil = isFoil(l.finish) || pricedFoilOnly(l)
      return {
        idProduct: l.idProduct, name: l.finish ? finishName[l.finish] ?? l.finish : 'All finishes', trend: foil ? l.trendFoil : l.trend,
        low: foil ? l.lowFoil : l.low, current: l.idProduct === idProduct, address: cardmarketProduct(l.idProduct),
      }
    }),
    ...(await whereItIs(card, owned)),
    finishes: [...(comesIn.normal ? ['nonfoil' as const] : []), ...(comesIn.foil ? ['foil' as const] : [])],
  }
}

/** The page says what the picture shows: a back is a side of its own, everything on one side is read together. */
function sidesOf({ card, details, faces }: CardDetail): CardSide[] {
  const part = (f: Partial<CardFace>, heading: string | null = null): CardPart => ({
    heading, manaCost: f.manaCost || null, type: f.typeLine ?? '', stats: statsOf(f.typeLine ?? '', f.stats), text: f.oracleText || null, flavor: f.flavorText || null,
  })
  const printedAs = details.flavorName ?? null
  // an art card, or the same card on both sides, still has its name twice: "Exhume // Exhume"
  const once = (text: string) => { const [one, other, ...more] = text.split(' // '); return one === other && !more.length ? one : text }
  if (!faces.length) return [{ title: once(card.name), printedAs, parts: [part({ ...details, typeLine: details.typeLine && once(details.typeLine) })] }]
  if (details.imageBack) return faces.map((f) => ({ title: f.name ?? card.name, printedAs: f.flavorName, parts: [part(f)] }))
  // the halves of a split card are equals; elsewhere the first part is the card, and the rest comes with it
  const title = details.layout === 'split' ? card.name : faces[0].name ?? card.name
  return [{ title, printedAs, parts: faces.map((f) => part(f, f.name === title ? null : f.name)) }]
}

/** Power and toughness speak for themselves, a lone number doesn't. */
const statsOf = (type: string, stats: string | null | undefined) =>
  (!stats ? null : stats.includes('/') ? stats : /Planeswalker/.test(type) ? `Loyalty ${stats}` : /Battle/.test(type) ? `Defense ${stats}` : stats)

function pricesOf({ card, listings, owned }: CardDetail, foil: boolean): FinishPrices {
  const l = listingFor(card, listings, foil), paid = owned.filter((o) => o.foil === foil && o.unitPriceCents !== null)
  const copies = paid.reduce((n, o) => n + o.quantity, 0)
  return {
    foil, idProduct: l.idProduct, trend: foil ? l.trendFoil : l.trend, low: foil ? l.lowFoil : l.low, avg7: foil ? l.avg7Foil : l.avg7,
    paid: copies ? Math.round(paid.reduce((sum, o) => sum + o.unitPriceCents! * o.quantity, 0) / copies) : null,
  }
}

const boardName: Record<string, string> = { commander: 'Commander', main: 'Main deck', maybe: 'Sideboard' }

/** The copies of a card in any printing, this one first. */
async function whereItIs(card: CardSummary, owned: CollectionItem[]): Promise<Pick<CardView, 'inCollections' | 'onLists' | 'inDecks'>> {
  const [mine, wanted, known] = await Promise.all([card.oracleId ? collection.itemsForCard(card.oracleId) : owned, listed(), places()])
  const inDecks = card.oracleId ? await query<{ id: number; deckId: number; board: string; scryfallId: string; finish: Finish; quantity: number }>(`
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
      const each = price ? copyValue(price, isFoil(c.finish)) : null
      return {
        nos: [c.id], placeId: c.deckId, place: name('deck', c.deckId), quantity: c.quantity, image: p?.imageNormal ?? null,
        line: line(c.scryfallId !== card.printingId && p && `${p.setCode.toUpperCase()} #${p.collectorNumber}`, boardName[c.board], isFoil(c.finish) && 'Foil'),
        value: each === null ? null : each * c.quantity, gain: null,
      }
    }),
  }
}
