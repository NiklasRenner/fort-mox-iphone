/** The sheet that adds a card. */
import type { CardSummary, Finish } from '../../api/types'
import { frontName } from '../../lib/deck'
import { finishList, isFoil } from '../../lib/finish'
import { finishesOf, samePrinting } from '../../lib/listings'
import { copyValue } from '../../lib/value'
import * as catalog from '../../phone/catalog'
import { byIds, canBeCommander, listingKey, listings as sellers } from '../../phone/printings'
import { setLabel } from './tiles'

export interface FinishChoice { finish: Finish; idProduct: number; value: number | null }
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
  const comesIn = (c: CardSummary): Finish[] => {
    const list = c.printingId && known.has(c.printingId) ? finishList(known.get(c.printingId)!.finishes) : [], from = finishesOf(c)
    return list.length ? list : [...(from.normal ? ['nonfoil' as const] : []), ...(from.foil ? ['foil' as const] : [])]
  }
  const selling = await sellers(all.flatMap((c) => (c.printingId ? comesIn(c).map((finish) => ({ printingId: c.printingId!, finish })) : [])))
  const prices = await catalog.summaries(selling.values())
  const choices = all.map((c): PrintingChoice => ({
    idProduct: c.idProduct, label: setLabel(c) || (c.setName ?? 'Unknown set'), setName: c.setName, image: c.imageNormal,
    finishes: comesIn(c).map((finish) => {
      const sold = prices.get((c.printingId && selling.get(listingKey(c.printingId, finish))) || c.idProduct) ?? c
      return { finish, idProduct: sold.idProduct, value: copyValue(sold, isFoil(finish)) }
    }),
  }))
  const values = choices.flatMap((c) => c.finishes.flatMap((f) => f.value ?? []))
  return {
    name: frontName(card.name), manaCost: details.manaCost || null, printings: choices, cheapest: values.length ? Math.min(...values) : null,
    canBeCommander: !!card.printingId && known.has(card.printingId) && canBeCommander(known.get(card.printingId)!),
  }
}
