/**
 * What is in the repository, in the folder fort-mox: a line for each thing, by its permanent id, so that git keeps only what changed. Cards are
 * numbers of Cardmarket and Scryfall: names and pictures everyone can look up. No database here.
 */
import type { AnyFinish, DeckBoard, Finish } from '../../api/types'
import { Refused } from '../db'

export interface Collection { id: string; name: string; cover?: number; created: string }
/** A card that you no longer have keeps a line, so that another phone doesn't bring it back; `order` also when you read the order again. */
export interface Card {
  id: string; product: number; gone?: string
  /** The bought card it is, see copy_order in mine.sql, and what became of the order. */
  order?: string; status?: string
  foil?: 1; condition?: string; language?: string; paid?: number; got?: string; added?: string; note?: string; trade?: 1
  /** The collection it is in. */
  in?: string
}
export interface ListCard { product: number; any?: 1; finish: AnyFinish; count: number; added: string }
export interface List { id: string; name: string; cover?: number; created: string; cards: ListCard[] }
export interface DeckCard { board: DeckBoard; card: string; finish: Finish; count: number; added: string }
export interface Deck { id: string; name: string; format: string; about?: string; created: string; updated: string; cards: DeckCard[] }
/** A printing you picked yourself for a listing. */
export interface Link { product: number; card: string; note?: string; created: string }

export interface Everything { collections: Collection[]; cards: Card[]; lists: List[]; decks: Deck[]; links: Link[] }
export type Files = Record<string, string>

const FORMAT = 1
const listCardKey = (c: ListCard) => `${c.product} ${c.any ?? 0} ${c.finish}`
const deckCardKey = (c: DeckCard) => `${c.board} ${c.card} ${c.finish}`
/** What tells one thing from another. */
export const keys = {
  collections: (c: Collection) => c.id, cards: (c: Card) => c.id, lists: (l: List) => l.id, decks: (d: Deck) => d.id, links: (l: Link) => String(l.product),
  listCards: listCardKey, deckCards: deckCardKey,
}

const sorted = <T>(all: T[], key: (one: T) => string) => all.map((one) => [key(one), one] as const).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)).map(([, one]) => one)
const lines = (all: object[]) => all.map((one) => `${JSON.stringify(one)}\n`).join('')

/** The same things always give the same files. What is missing or zero isn't written. */
export function write(all: Everything): Files {
  const cards = sorted(all.cards, keys.cards)
  return {
    'backup.json': `${JSON.stringify({ format: FORMAT })}\n`,
    'collections.jsonl': lines(sorted(all.collections, keys.collections).map(({ id, name, cover, created }) => ({ id, name, cover, created }))),
    'cards.jsonl': lines(cards.filter((c) => !c.gone).map(({ id, product, foil, condition, language, paid, got, added, note, trade, in: where, order, status }) =>
      ({ id, product, foil, condition, language, paid, got, added, note, trade, in: where, order, status }))),
    'gone.jsonl': lines(cards.filter((c) => c.gone).map(({ id, product, gone, order, status }) => ({ id, product, gone, order, status }))),
    'lists.jsonl': lines(sorted(all.lists, keys.lists).map(({ id, name, cover, created, cards }) =>
      ({ id, name, cover, created, cards: sorted(cards, listCardKey).map(({ product, any, finish, count, added }) => ({ product, any, finish, count, added })) }))),
    'decks.jsonl': lines(sorted(all.decks, keys.decks).map(({ id, name, format, about, created, updated, cards }) =>
      ({ id, name, format, about, created, updated, cards: sorted(cards, deckCardKey).map(({ board, card, finish, count, added }) => ({ board, card, finish, count, added })) }))),
    'links.jsonl': lines(sorted(all.links, keys.links).map(({ product, card, note, created }) => ({ product, card, note, created }))),
  }
}

type Kind = 'text' | 'number' | 'count' | 'one' | 'finish' | 'any finish' | 'board'
const FITS: Record<Kind, (v: unknown) => boolean> = {
  text: (v) => typeof v === 'string',
  number: (v) => Number.isSafeInteger(v),
  count: (v) => Number.isSafeInteger(v) && (v as number) > 0,
  one: (v) => v === 1,
  finish: (v) => v === 'nonfoil' || v === 'foil' || v === 'etched',
  'any finish': (v) => v === 'any' || FITS.finish(v),
  board: (v) => v === 'commander' || v === 'main' || v === 'maybe',
}
/** The fields of a line; those with a ? may be missing. */
const SHAPES = {
  collections: { id: 'text', name: 'text', 'cover?': 'number', created: 'text' },
  cards: {
    id: 'text', product: 'number', 'foil?': 'one', condition: 'text', 'language?': 'text', 'paid?': 'number', got: 'text', added: 'text', 'note?': 'text', 'trade?': 'one',
    'in?': 'text', 'order?': 'text', 'status?': 'text',
  },
  gone: { id: 'text', product: 'number', gone: 'text', 'order?': 'text', 'status?': 'text' },
  lists: { id: 'text', name: 'text', 'cover?': 'number', created: 'text' },
  listCards: { product: 'number', 'any?': 'one', finish: 'any finish', count: 'count', added: 'text' },
  decks: { id: 'text', name: 'text', format: 'text', 'about?': 'text', created: 'text', updated: 'text' },
  deckCards: { board: 'board', card: 'text', finish: 'finish', count: 'count', added: 'text' },
  links: { product: 'number', card: 'text', 'note?': 'text', created: 'text' },
} satisfies Record<string, Record<string, Kind>>

/** Anyone who may write to the repository can have changed it, so nothing is taken on trust. A line that isn't right stops everything: leaving it out could lose a card. */
export function read(files: Files): Everything {
  const about = files['backup.json']
  let format: unknown
  try { format = (JSON.parse(about) as { format?: unknown }).format } catch { /* said below */ }
  if (!Number.isSafeInteger(format)) throw new Refused("The backup in the repository can't be read.")
  if ((format as number) > FORMAT) throw new Refused('The backup was made by a newer Fort Mox. Update the app first.')

  const part = <T>(name: string, shape: Record<string, Kind>, key: (one: T) => string, inside?: { shape: Record<string, Kind>; key(one: never): string }): T[] => {
    const seen = new Set<string>()
    return (files[`${name}.jsonl`] ?? '').split('\n').flatMap((line, i): T[] => {
      if (!line.trim()) return []
      const wrong = () => new Refused(`The backup in the repository is damaged: line ${i + 1} of ${name}.jsonl.`)
      let one: Record<string, unknown>
      try { one = JSON.parse(line) as Record<string, unknown> } catch { throw wrong() }
      const fits = (o: unknown, shape: Record<string, Kind>) => !!o && typeof o === 'object' && Object.entries(shape).every(([field, kind]) => {
        const value = (o as Record<string, unknown>)[field.replace('?', '')]
        return value === undefined || value === null ? field.endsWith('?') : FITS[kind](value)
      })
      if (!fits(one, shape) || seen.has(key(one as T))) throw wrong()
      seen.add(key(one as T))
      if (inside) {
        const cards = one.cards
        if (!Array.isArray(cards) || !cards.every((c) => fits(c, inside.shape)) || new Set(cards.map((c) => inside.key(c as never))).size < cards.length) throw wrong()
      }
      return [one as T]
    })
  }
  const cards = part<Card>('cards', SHAPES.cards, keys.cards), here = new Set(cards.map(keys.cards))
  return {
    collections: part('collections', SHAPES.collections, keys.collections),
    cards: [...cards, ...part<Card>('gone', SHAPES.gone, keys.cards).filter((c) => !here.has(c.id))],
    lists: part('lists', SHAPES.lists, keys.lists, { shape: SHAPES.listCards, key: listCardKey }),
    decks: part('decks', SHAPES.decks, keys.decks, { shape: SHAPES.deckCards, key: deckCardKey }),
    links: part('links', SHAPES.links, keys.links),
  }
}
