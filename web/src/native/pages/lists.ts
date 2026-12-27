/** Collections and lists of cards you want. */
import type { CollectionEntry, ValuePoint } from '../../api/types'
import { isFoil } from '../../lib/finish'
import { copyValue, copyValuePrev } from '../../lib/value'
import * as catalog from '../../phone/catalog'
import * as collection from '../../phone/collection'
import { cheapest, listLabel, listRows, place, type ListRow, type PlaceKind } from '../../phone/places'
import { setLabel, tile, type Tile } from './tiles'

/** A row of a list, and as if you owned it, so that it can be sorted and filtered like your cards. */
export interface Listed { row: ListRow; entry: CollectionEntry }

export async function listed(list?: number): Promise<Listed[]> {
  const rows = await listRows(list), ids = rows.map((r) => r.idProduct)
  const [cards, low] = await Promise.all([catalog.summaries(ids), cheapest(rows.filter((r) => r.anyPrinting).map((r) => r.idProduct))])
  return rows.flatMap((row) => {
    const card = cards.get(row.idProduct)
    if (!card) return []
    const price = row.anyPrinting ? low.get(row.idProduct) ?? card : card
    const foil = isFoil(row.finish)
    const value = row.finish !== 'any' ? copyValue(price, foil)
      : row.anyPrinting && price.value !== null && price.valueFoil !== null ? Math.min(price.value, price.valueFoil) : copyValue(price, false)
    return [{ row, entry: {
      card, foil, quantity: row.quantity, unitValueCents: value, valueCents: value === null ? null : value * row.quantity, paidCents: 0, pricedQuantity: 0,
      unitValuePrevCents: row.anyPrinting ? null : copyValuePrev(card, foil), itemIds: [row.id],
      copies: [{ id: row.id, quantity: row.quantity, unitPriceCents: null, acquiredOn: row.addedAt.slice(0, 10), addedAt: row.addedAt, nos: [row.id] }],
    } }]
  })
}

export const total = (list: Listed[]) => list.reduce((sum, l) => sum + (l.entry.valueCents ?? 0), 0)

export const listTile = ({ row, entry: e }: Listed): Tile => tile(e.card, e.foil, e.quantity, {
  id: `row ${row.id}`, nos: [row.id], from: row.anyPrinting && e.unitValueCents !== null, value: e.unitValueCents, total: e.valueCents,
  ...(row.anyPrinting && { setName: 'Any printing', changePct: null, doubt: null }), ...(!e.foil && { foilName: null }),
  line: [row.quantity > 1 && `${row.quantity}×`, row.anyPrinting ? 'Any printing' : setLabel(e.card), listLabel(row)?.toLowerCase()].filter(Boolean).join(' · '),
})

type Worth = Awaited<ReturnType<typeof collection.summary>>
/** The day a change is counted from; null while there is nothing to compare with. */
export const sinceWhen = (s: Worth) => (s.previousPriceDate && s.previousPriceDate !== s.priceDate ? s.previousPriceDate : null)
export const worthOf = (s: Worth) => ({ cards: s.cards, valueCents: s.valueCents, changeCents: sinceWhen(s) ? s.valueCents - s.valuePrevCents : null })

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
  return { id, name, ...worthOf(s), history, ...art }
}
