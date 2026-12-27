/** Scryfall's printings as decks and the scanner need them: by id, by set and number, by name, and the listing that sells one. */
import type { DeckFinish } from '../api/types'
import { first, query } from './db'

export interface Printing {
  id: string; oracleId: string | null; name: string; setCode: string; setName: string; collectorNumber: string; releasedAt: string | null
  manaCost: string | null; typeLine: string | null; oracleText: string | null; cmc: number | null; colorIdentity: string | null
  finishes: string | null; imageNormal: string | null; imageArtCrop: string | null; imageBack: string | null; artist: string | null
  legalities: string | null; gameChanger: number
}

const SELECT = `
  SELECT id, oracle_id, name, set_code, set_name, collector_number, released_at, mana_cost, type_line, oracle_text, cmc, color_identity,
         finishes, image_normal, image_art_crop, image_back, artist, legalities, COALESCE(game_changer, 0) AS game_changer
  FROM scryfall_card sc`
const PLAYABLE = "COALESCE(sc.layout, '') NOT IN ('art_series', 'token', 'double_faced_token', 'emblem')"

export const finishList = (p: Pick<Printing, 'finishes'>) => (p.finishes?.split(',') ?? []) as DeckFinish[]

/** The finish that a listing sold in one finish comes in; to us, a special foil (surge, ripple ...) is a foil. */
export const listingFinish = (finish: string | null): DeckFinish | undefined =>
  finish === null ? undefined : finish === 'nonfoil' || finish === 'etched' ? finish : 'foil'

/** Legendary creatures, and cards whose text says so. */
export const canBeCommander = (p: Printing) => {
  const type = (p.typeLine ?? '').split(' // ')[0]
  return (type.includes('Legendary') && type.includes('Creature')) || !!p.oracleText?.includes('can be your commander')
}

/** Basic lands and cards like Relentless Rats. */
export const anyNumber = (p: Printing) =>
  !!p.typeLine?.startsWith('Basic') || !!p.oracleText?.includes('A deck can have any number of cards named')

export async function byIds(ids: Iterable<string>): Promise<Map<string, Printing>> {
  const rows = await query<Printing>(`${SELECT} WHERE id IN (SELECT value FROM json_each(:ids))`, { ids: [...new Set(ids)] })
  return new Map(rows.map((p) => [p.id, p]))
}

export const bySetAndNumber = (setCode: string, number: string) =>
  first<Printing>(`${SELECT} WHERE set_code = :set AND collector_number = :number AND ${PLAYABLE} LIMIT 1`, { set: setCode.toLowerCase(), number })

/**
 * The printing to use for a name alone: in that set if it has one, else one you own, else the newest paper, non-promo
 * one. The name may be a double-faced card's front alone.
 */
export async function byName(name: string, setCode: string | null): Promise<Printing | undefined> {
  const order = `AND ${PLAYABLE} ORDER BY (:set <> '' AND set_code = :set COLLATE NOCASE) DESC, COALESCE(digital, 0),
      EXISTS (SELECT 1 FROM owned_item o JOIN product p ON p.id_product = o.id_product
              WHERE p.printing_id = sc.id OR (p.printing_id IS NULL AND p.scryfall_id = sc.id)) DESC,
      promo, image_normal IS NULL, released_at DESC, id LIMIT 1`
  const set = setCode ?? ''
  const exact = await first<Printing>(`${SELECT} WHERE name = :name COLLATE NOCASE ${order}`, { name, set })
  if (exact || name.includes(' // ')) return exact
  return first<Printing>(`${SELECT} WHERE name LIKE :front ${order}`, { front: `${name} // %`, set })
}

/** Every paper printing of a card, newest first. */
export const printingsOf = (oracleId: string) =>
  query<Printing>(`${SELECT} WHERE oracle_id = :oracle AND COALESCE(digital, 0) = 0 AND ${PLAYABLE}
    ORDER BY released_at DESC, set_code, length(collector_number), collector_number`, { oracle: oracleId })

export const listingKey = (printingId: string, finish: string) => `${printingId} ${finish}`

/**
 * The Cardmarket listing that sells each printing in each finish, by listingKey. Best first: a listing of only that
 * finish; one that is this printing, not one that borrows its art; one with a price in that finish; a plain foil before a
 * special one; shown before hidden; the oldest.
 */
export async function listings(wanted: { printingId: string; finish: string }[]): Promise<Map<string, number>> {
  interface Listing { idProduct: number; printing: string; exact: number; finish: string | null; special: number; hidden: number; pricedNonfoil: number; pricedFoil: number }
  const rows = wanted.length === 0 ? [] : await query<Listing>(`
    WITH wanted AS (SELECT DISTINCT value AS id FROM json_each(:ids))
    SELECT p.id_product, w.id AS printing, p.printing_id IS NOT NULL AS exact, p.finish, p.foil_treatment IS NOT NULL AS special, p.hidden,
           COALESCE(e.has_nonfoil, 0) AS priced_nonfoil, COALESCE(e.has_foil, 0) AS priced_foil
    FROM wanted w JOIN product p ON p.scryfall_id = w.id LEFT JOIN price_evidence e ON e.id_product = p.id_product
    WHERE p.is_mtg = 1 AND COALESCE(p.printing_id, w.id) = w.id`, { ids: wanted.map((k) => k.printingId) })
  const out = new Map<string, number>()
  for (const { printingId, finish } of wanted) {
    const rank = (l: Listing) =>
      [l.finish === null, !l.exact, !(finish === 'nonfoil' ? l.pricedNonfoil : l.pricedFoil), l.special, l.hidden].map(Number)
    const fits = rows.filter((l) => l.printing === printingId && (l.finish === null || l.finish === finish))
    const [best] = fits.sort((a, b) => {
      const x = rank(a), y = rank(b)
      const at = x.findIndex((v, i) => v !== y[i])
      return at < 0 ? a.idProduct - b.idProduct : x[at] - y[at]
    })
    if (best) out.set(listingKey(printingId, finish), best.idProduct)
  }
  return out
}

/** Copies you own of these cards: of each printing, and of the card in any printing. */
export async function ownedCopies(oracleIds: Iterable<string>): Promise<{ byPrinting: Map<string, number>; byCard: Map<string, number> }> {
  const rows = await query<{ oracleId: string; printing: string | null; copies: number }>(`
    SELECT p.oracle_id, COALESCE(p.printing_id, p.scryfall_id) AS printing, COUNT(*) AS copies
    FROM owned_item o JOIN product p ON p.id_product = o.id_product
    WHERE p.oracle_id IN (SELECT value FROM json_each(:ids)) GROUP BY 1, 2`, { ids: [...new Set(oracleIds)] })
  const byPrinting = new Map<string, number>(), byCard = new Map<string, number>()
  for (const r of rows) {
    if (r.printing) byPrinting.set(r.printing, (byPrinting.get(r.printing) ?? 0) + r.copies)
    byCard.set(r.oracleId, (byCard.get(r.oracleId) ?? 0) + r.copies)
  }
  return { byPrinting, byCard }
}
