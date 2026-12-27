/** How a card is finished. Scryfall knows three ways; anything special (surge, ripple ...) is a foil with a name of its own. */
import type { AnyFinish, Finish } from '../api/types'

const FINISHES: Finish[] = ['nonfoil', 'foil', 'etched']

/** Whether it is worth a foil's price. "any" isn't. */
export const isFoil = (finish: string | null) => finish !== null && finish !== 'nonfoil' && finish !== ('any' satisfies AnyFinish)

/** The finishes a printing comes in, by Scryfall's list ("nonfoil,foil"). Empty when nobody knows. */
export function finishList(finishes: string | null | undefined): Finish[] {
  const known = (finishes ?? '').split(',').map((f) => f.trim())
  return FINISHES.filter((f) => known.includes(f))
}

/** The ones to choose from: normal and foil when nobody knows. */
export function finishesToPick(finishes: string | null | undefined): Finish[] {
  const list = finishList(finishes)
  return list.length ? list : ['nonfoil', 'foil']
}

/** A finish nobody chose: normal when the card comes in it, else its only one. */
export const likelyFinish = (finishes: string | null | undefined): Finish => finishList(finishes)[0] ?? 'nonfoil'

/** The finish of a listing that Cardmarket sells in one finish only; `finish` is Scryfall's word, or a special foil's name. */
export const listingFinish = (finish: string | null): Finish | undefined =>
  finish === null ? undefined : finish === 'nonfoil' || finish === 'etched' ? finish : 'foil'

/** Names of finishes, and of special foils by Scryfall's promo_types name (the same list as Core/catalog/names.cpp). */
export const finishName: Record<string, string> = {
  nonfoil: 'Normal', foil: 'Foil', etched: 'Etched foil',
  doublerainbow: 'Double rainbow foil', surgefoil: 'Surge foil', silverfoil: 'Silver foil', ripplefoil: 'Ripple foil',
  galaxyfoil: 'Galaxy foil', rainbowfoil: 'Rainbow foil', halofoil: 'Halo foil', textured: 'Textured foil',
  stepandcompleat: 'Step-and-compleat foil', fracturefoil: 'Fracture foil', raisedfoil: 'Raised foil',
  manafoil: 'Mana foil', gilded: 'Gilded foil', confettifoil: 'Confetti foil', neonink: 'Neon ink foil',
  oilslick: 'Oil slick foil', invisibleink: 'Invisible ink foil', facetfoil: 'Facet foil', dazzlefoil: 'Dazzle foil',
  dragonscalefoil: 'Dragon scale foil', cosmicfoil: 'Cosmic foil', singularityfoil: 'Singularity foil',
  chocobotrackfoil: 'Chocobo track foil', firstplacefoil: 'First place foil', embossed: 'Embossed foil',
}
