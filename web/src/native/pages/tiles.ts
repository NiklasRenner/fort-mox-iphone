/** A card as every list of cards shows it. */
import type { CardSummary, Fraction } from '../../api/types'
import { ownedCounts } from '../../lib/cardsView'
import { gain, type OwnedRow } from '../../lib/collectionFilter'
import { frontName } from '../../lib/deck'
import { finishName } from '../../lib/finish'
import { pctChange } from '../../lib/format'
import { linkMethodInfo } from '../../lib/linkMethod'
import { tileFoilBadge } from '../../lib/listings'
import { copyValue, copyValuePrev } from '../../lib/value'
import * as catalog from '../../phone/catalog'
import * as collection from '../../phone/collection'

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
export const setLabel = (c: CardSummary) => [c.setCode?.toUpperCase(), c.collectorNumber && `#${c.collectorNumber}`].filter(Boolean).join(' ')

export function tile(card: CardSummary, foil: boolean, copies: number, extra: Partial<Tile> = {}): Tile {
  const value = copyValue(card, foil)
  return {
    id: `${card.idProduct}${foil ? ' foil' : ''}`, idProduct: card.idProduct, foil, name: frontName(card.name), setName: card.setName,
    image: card.imageNormal, imageBack: card.imageBack, art: card.imageArtCrop, artist: card.artist,
    foilName: card.finish === 'etched' ? finishName.etched : tileFoilBadge(card, foil), etched: card.finish === 'etched',
    doubt: linkMethodInfo[card.linkMethod]?.badge ?? null, copies, nos: [], from: false, value, changePct: pctChange(copyValuePrev(card, foil), value),
    line: [setLabel(card), card.rarity, card.releasedAt?.slice(0, 4)].filter(Boolean).join(' · '), total: value, paid: null, gain: null, ...extra,
  }
}

export const ownedTile = (e: OwnedRow): Tile => tile(e.card, e.cardFoil ?? e.foil, e.quantity, {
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
