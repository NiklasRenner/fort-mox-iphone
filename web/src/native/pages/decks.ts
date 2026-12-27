/** Decks, and the page of one. */
import type { Deck, DeckCard, DeckSummary, Fraction } from '../../api/types'
import {
  averageManaValue, deckSize, deckTerm, frontName, grouped, groupValue, identityCost, manaCurve, ownership, problems, typeCounts,
  type GroupBy, type SortBy,
} from '../../lib/deck'
import { plural } from '../../lib/format'
import { formatLabel } from '../../lib/formats'
import * as catalog from '../../phone/catalog'
import { query } from '../../phone/db'
import * as decks from '../../phone/decks'
import { cards, type CardsAsked } from './cards'
import type { Tile } from './tiles'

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
