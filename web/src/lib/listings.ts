import type { CardSummary } from '../api/types'
import { finishList, finishName, isFoil } from './finish'
import { pricedFoilOnly } from './value'

// A Scryfall printing can have several Cardmarket listings, split by finish (LotR Holiday Release sells the non-foil and
// the holiday foil separately). These helpers name them and pick the listing whose prices to show for a finish.

/** The special foil's name ("Fracture foil") when a listing's foil is one, else null. */
export function treatmentName(listing: CardSummary): string | null {
  return (listing.foilTreatment && finishName[listing.foilTreatment]) || null
}

/**
 * Badge on a card tile: "Foil" or the special foil's name for a foil copy, and the special foil's name for a
 * listing that only sells that foil (so a search shows "Fracture foil" on Krang). Null when there's nothing to say.
 */
export function tileFoilBadge(card: CardSummary, foil: boolean): string | null {
  const special = treatmentName(card)
  if (foil) return special ?? 'Foil'
  const foilOnly = pricedFoilOnly(card)
  return special && (foilOnly || isFoil(card.finish)) ? special : null
}

/** Whether a listing sells that finish: one split off by finish sells only its own (etched and special foils count as foil). */
function sells(listing: CardSummary, foil: boolean): boolean {
  return listing.finish === null || isFoil(listing.finish) === foil
}

/** The listing to price a finish by: the card itself when it sells it, else the printing's plain listing of it. */
export function listingFor(card: CardSummary, listings: CardSummary[], foil: boolean): CardSummary {
  if (sells(card, foil)) return card
  // a plain foil before an etched or special one
  const plainFinish = (l: CardSummary) => l.finish === null || l.finish === 'nonfoil' || l.finish === 'foil'
  return listings.find((l) => l.idProduct !== card.idProduct && sells(l, foil) && plainFinish(l))
    ?? listings.find((l) => l.idProduct !== card.idProduct && sells(l, foil))
    ?? card
}

/** Same printing (or, for a listing that only borrows its art, the same listing). */
export function samePrinting(a: CardSummary, b: CardSummary): boolean {
  return a.printingId ? a.printingId === b.printingId : a.idProduct === b.idProduct
}

/** Which finishes this printing comes in, from Scryfall's list (or, without one, from which prices exist). */
export function finishesOf(card: Pick<CardSummary, 'trend' | 'trendFoil'>, scryfallFinishes?: string) {
  const list = finishList(scryfallFinishes)
  if (list.length) return { normal: list.includes('nonfoil'), foil: list.some(isFoil) }
  return { normal: !pricedFoilOnly(card), foil: card.trendFoil !== null || card.trend === null }
}

/** Key of ownedPrintings: the Scryfall printing, or the listing itself when it only borrows art. */
export const printingKey = (c: CardSummary) => c.printingId ?? `product:${c.idProduct}`

/** The printings you own first, each part in the order it came in. `owned`: copies per printingKey. */
export function ownedFirst(printings: CardSummary[], owned: Record<string, number>): CardSummary[] {
  const mine = (p: CardSummary) => (owned[printingKey(p)] ?? 0) > 0
  return [...printings.filter(mine), ...printings.filter((p) => !mine(p))]
}

/** The product's page on Cardmarket. */
export const cardmarketProduct = (id: number) => `https://www.cardmarket.com/en/Magic/Products?idProduct=${id}`
