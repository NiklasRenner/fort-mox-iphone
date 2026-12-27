import type { DeckCard } from '../api/types'
import { formatLabel, hasCommander } from './formats'

/** How many cards a deck of that format has, or null when it isn't a fixed number. */
export const deckSize = (format: string) => (hasCommander(format) ? 100 : null)

/**
 * The groups a deck list is shown in, in this order. Grouped by type a card goes in the first type its front face has;
 * with no grouping the deck is one "Cards" group. Commander and Maybeboard are always their own groups.
 */
const GROUPS = ['Commander', 'Cards', 'Creatures', 'Planeswalkers', 'Battles', 'Instants', 'Sorceries', 'Artifacts',
  'Enchantments', 'Lands', 'Other', 'Maybeboard'] as const
export type Group = (typeof GROUPS)[number]
/** The card types, in list order: the groups a face can belong to. */
const TYPE_GROUPS: Group[] = ['Creatures', 'Planeswalkers', 'Battles', 'Instants', 'Sorceries', 'Artifacts', 'Enchantments', 'Lands', 'Other']

export type GroupBy = 'type' | 'none'
export type SortBy = 'name' | 'mana' | 'price'
const BY_TYPE: [string, Group][] = [
  ['Creature', 'Creatures'], ['Planeswalker', 'Planeswalkers'], ['Battle', 'Battles'], ['Land', 'Lands'],
  ['Instant', 'Instants'], ['Sorcery', 'Sorceries'], ['Artifact', 'Artifacts'], ['Enchantment', 'Enchantments'],
]

/** The type group of one face's type line. An artifact creature is a creature; a land creature (Dryad Arbor) a land. */
function faceGroup(typeLine: string | undefined): Group {
  const t = typeLine ?? ''
  if (t.includes('Land')) return 'Lands'
  for (const [type, group] of BY_TYPE) if (t.includes(type)) return group
  return 'Other'
}

export function groupOf(card: Pick<DeckCard, 'board' | 'typeLine'>, by: GroupBy = 'type'): Group {
  if (card.board === 'commander') return 'Commander'
  if (card.board === 'maybe') return 'Maybeboard'
  if (by === 'none') return 'Cards'
  return faceGroup((card.typeLine ?? '').split(' // ')[0])
}

export interface CardGroup {
  group: Group
  cards: DeckCard[]
  count: number
}

const byName = (a: DeckCard, b: DeckCard) => a.name.localeCompare(b.name)
const SORTS: Record<SortBy, (a: DeckCard, b: DeckCard) => number> = {
  name: byName,
  // cards without a mana value (lands) last
  mana: (a, b) => (a.cmc ?? 99) - (b.cmc ?? 99) || byName(a, b),
  // dearest first; unpriced last
  price: (a, b) => (b.unitValueCents ?? -1) * b.quantity - (a.unitValueCents ?? -1) * a.quantity || byName(a, b),
}

/** Cards grouped by GROUPS (empty groups left out), each group sorted. */
export function grouped(cards: DeckCard[], by: GroupBy = 'type', sort: SortBy = 'name'): CardGroup[] {
  const groups = new Map<Group, DeckCard[]>()
  for (const c of cards) {
    const g = groupOf(c, by)
    groups.set(g, [...(groups.get(g) ?? []), c])
  }
  return GROUPS.filter((g) => groups.has(g)).map((g) => {
    const list = groups.get(g)!.sort(SORTS[sort])
    return { group: g, cards: list, count: list.reduce((n, c) => n + c.quantity, 0) }
  })
}

export interface TypeCount { group: Group; count: number; withBacks: number }

/**
 * Copies of each card type in the main deck (not the commander or the maybeboard). count goes by the front face, like
 * the list; withBacks also counts cards whose other face is that type, such as a modal double-faced spell with a land
 * back ("Lands 34 (37)"). Types with neither are left out.
 */
export function typeCounts(cards: DeckCard[]): TypeCount[] {
  const front = new Map<Group, number>()
  const back = new Map<Group, number>()
  for (const c of cards) {
    if (c.board !== 'main') continue
    const [f, b] = (c.typeLine ?? '').split(' // ')
    const fg = faceGroup(f)
    front.set(fg, (front.get(fg) ?? 0) + c.quantity)
    if (b === undefined) continue
    const bg = faceGroup(b)
    if (bg !== fg) back.set(bg, (back.get(bg) ?? 0) + c.quantity)
  }
  return TYPE_GROUPS.filter((g) => front.has(g) || back.has(g))
    .map((g) => ({ group: g, count: front.get(g) ?? 0, withBacks: (front.get(g) ?? 0) + (back.get(g) ?? 0) }))
}

/** Copies per mana value 0..7+ (index 7 = 7 or more), lands and the maybeboard left out. */
export function manaCurve(cards: DeckCard[]): number[] {
  const curve = new Array(8).fill(0)
  for (const c of cards) {
    if (c.board === 'maybe' || groupOf(c) === 'Lands' || c.cmc === null) continue
    curve[Math.min(7, Math.floor(c.cmc))] += c.quantity
  }
  return curve
}

/** Average mana value of the non-land cards in the deck, or null with none. */
export function averageManaValue(cards: DeckCard[]): number | null {
  let total = 0, n = 0
  for (const c of cards) {
    if (c.board === 'maybe' || groupOf(c) === 'Lands' || c.cmc === null) continue
    total += c.cmc * c.quantity
    n += c.quantity
  }
  return n === 0 ? null : total / n
}

/** What is wrong with a card in this deck, for its warning marker; empty when nothing is. */
export function problems(c: DeckCard, format: string): string[] {
  const out: string[] = []
  if (c.legal === false) out.push(`Not legal in ${formatLabel(format)}`)
  if (c.bannedAsCommander) out.push(`Banned commander in ${formatLabel(format)}`)
  if (c.outsideIdentity) out.push("Outside the commander's colour identity")
  if (c.tooMany) out.push('More than one copy in a singleton deck')
  return out
}

/** Mana symbols for a colour identity, e.g. "WB" → "{W}{B}", colourless → "{C}". */
export function identityCost(identity: string | null): string | null {
  if (identity === null) return null
  return identity === '' ? '{C}' : [...identity].map((c) => `{${c}}`).join('')
}

/** Value of a group: each card's price times its copies (cards Cardmarket has no price for count as 0). */
export function groupValue(cards: DeckCard[]): number {
  return cards.reduce((sum, c) => sum + (c.unitValueCents ?? 0) * c.quantity, 0)
}

export interface Ownership { cards: number; anyPrinting: number; exactPrinting: number }

/**
 * How much of the deck (commander + main) your collection covers: in any printing of each card, and in the very
 * printing the deck names (any finish). Copies are handed out to the deck's rows in order, so two rows of one card
 * can't both count the same copy (as DeckService.summary does for any printing).
 */
export function ownership(cards: DeckCard[]): Ownership {
  const leftAny = new Map<string, number>()
  const leftExact = new Map<string, number>()
  const take = (left: Map<string, number>, key: string | null, have: number, want: number) => {
    if (key === null) return 0
    const n = Math.min(left.get(key) ?? have, want)
    left.set(key, (left.get(key) ?? have) - n)
    return n
  }
  let total = 0, any = 0, exact = 0
  for (const c of cards) {
    if (c.board === 'maybe') continue
    total += c.quantity
    any += take(leftAny, c.oracleId, c.owned, c.quantity)
    exact += take(leftExact, c.scryfallId, c.ownedPrinting, c.quantity)
  }
  return { cards: total, anyPrinting: any, exactPrinting: exact }
}

/** The deck as a search term: deck:name, quoted when it has spaces, or deck:id when the name can't be quoted. */
export function deckTerm(deck: { id: number; name: string }) {
  if (deck.name.includes('"') || deck.name.trim() !== deck.name || deck.name === '') return `deck:${deck.id}`
  return /[\s()&|!]/.test(deck.name) ? `deck:"${deck.name}"` : `deck:${deck.name}`
}

/** "Ajani, Nacatl Pariah // Ajani, Nacatl Avenger" → "Ajani, Nacatl Pariah": the list shows the front face. */
export function frontName(name: string) {
  return name.split(' // ')[0]
}
