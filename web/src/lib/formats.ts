import type { DeckFormat } from '../api/types'

/**
 * A card's standing in one format, as the card page shows it. "gameChanger" is Commander's game changer list: legal there.
 * "commanderBan" (banned as commander) and "companionBan" (banned as companion) are fine in the deck.
 */
export type Legality = 'legal' | 'restricted' | 'banned' | 'notLegal' | 'gameChanger' | 'commanderBan' | 'companionBan'

export interface FormatRow { format: string; label: string; legality: Legality }

/** The formats the app knows, by Scryfall's name for them, in the order the card page lists them. */
export const FORMATS: readonly [DeckFormat, string][] = [
  ['standard', 'Standard'], ['pioneer', 'Pioneer'], ['modern', 'Modern'], ['legacy', 'Legacy'],
  ['vintage', 'Vintage'], ['commander', 'Commander'], ['duel', 'Duel'],
  ['pauper', 'Pauper'],
]
export const isFormat = (format: string): format is DeckFormat => FORMATS.some(([key]) => key === format)
export const formatLabel = (format: string) => FORMATS.find(([key]) => key === format)?.[1] ?? format

/** Scryfall's key for Duel Commander. Its "restricted" cards are banned as commander but fine in the deck. */
export const DUEL_COMMANDER: DeckFormat = 'duel'
/** Formats with a commander and 100 cards, one of each. */
export const hasCommander = (format: string | undefined) => format === 'commander' || format === DUEL_COMMANDER

/**
 * Cards banned only as a companion, and where. Scryfall can't say this (it calls them legal), so the list is kept here,
 * from magic.wizards.com/en/banned-restricted-list and duelcommander.org/banlist (checked December 2026).
 */
const COMPANION_BANS: Record<string, readonly string[]> = { 'Lutri, the Spellchaser': ['commander', 'duel'] }

/**
 * One row per format from Scryfall's legalities JSON ({"modern":"banned",...}). A card on the game changer list shows
 * that in place of "legal" for Commander (a banned card is never on the list). Scryfall calls the cards Duel Commander
 * bans as commander only "restricted". A format the data doesn't mention (stored before we tracked it) is left out.
 */
export function formatRows(legalitiesJson: string | undefined | null, gameChanger: boolean, name = ''): FormatRow[] {
  let parsed: Record<string, string> = {}
  try { parsed = legalitiesJson ? JSON.parse(legalitiesJson) : {} } catch { return [] }
  if (!parsed || typeof parsed !== 'object' || Object.keys(parsed).length === 0) return []
  return FORMATS.filter(([format]) => format in parsed).map(([format, label]) => {
    const raw = parsed[format]
    let legality: Legality = raw === 'legal' ? 'legal' : raw === 'restricted' ? 'restricted' : raw === 'banned' ? 'banned' : 'notLegal'
    if (format === 'commander' && gameChanger && legality === 'legal') legality = 'gameChanger'
    if (format === 'duel' && legality === 'restricted') legality = 'commanderBan'
    if (legality === 'legal' && COMPANION_BANS[name]?.includes(format)) legality = 'companionBan'
    return { format, label, legality }
  })
}

/** Whether you can play the card in that format (everything but banned and not legal). */
export const playable = (l: Legality) => l !== 'banned' && l !== 'notLegal'

