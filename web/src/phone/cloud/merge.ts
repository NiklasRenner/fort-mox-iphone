/**
 * Puts together what changed on this phone and what changed elsewhere since both were the same (`base`). Git's own merge works on lines and
 * would count cards wrong; this works on cards. No database here.
 *
 * - A card only goes when somebody removed it: its line then stands in gone.jsonl. A line that is merely missing never costs you a card.
 * - What only one side changed is taken from that side. Both changed the same: this phone's, as the last one to say so; of a number of cards
 *   the higher. Both made the same thing apart from each other: the one in the repository, which other phones may have as well.
 * - A list, deck or collection that one side deleted stays when the other side changed it, or put cards in it.
 */
import { keys, type Card, type Everything } from './format'

type Fields = Record<string, unknown>
const same = (a: unknown, b: unknown): boolean => a === b || (typeof a === 'object' && JSON.stringify(a) === JSON.stringify(b))
const byKey = <T>(all: T[] | undefined, key: (one: T) => string) => new Map((all ?? []).map((one) => [key(one), one]))

/** Of these the higher or later one counts when both sides changed it. */
const HIGHEST = new Set(['count', 'updated'])

function fields<T extends object>(base: T | undefined, mine: T, theirs: T): T {
  const out: Fields = {}, [b, m, t] = [base as Fields | undefined, mine as Fields, theirs as Fields]
  const pick = (f: string) => {
    if (b && same(m[f], b[f])) return t[f]
    if (b && same(t[f], b[f])) return m[f]
    if (HIGHEST.has(f)) return (m[f] as number) > (t[f] as number) ? m[f] : t[f]
    return b ? m[f] : t[f] ?? m[f]
  }
  for (const f of new Set([...Object.keys(m), ...Object.keys(t)])) {
    const value = pick(f)
    if (value !== undefined && value !== null) out[f] = value
  }
  return out as T
}

/** Things that are deleted by leaving them out. */
function things<T extends object>(base: T[] | undefined, mine: T[], theirs: T[], key: (one: T) => string, together = fields<T>): T[] {
  const [b, m, t] = [byKey(base, key), byKey(mine, key), byKey(theirs, key)]
  return [...new Set([...m.keys(), ...t.keys()])].flatMap((k): T[] => {
    const [was, here, there] = [b.get(k), m.get(k), t.get(k)]
    if (here && there) return [together(was, here, there)]
    const left = (here ?? there)!
    return was && same(was, left) ? [] : [left]
  })
}

const withCards = <C extends object, T extends { cards: C[] }>(key: (one: C) => string) => (base: T | undefined, mine: T, theirs: T): T =>
  ({ ...fields<T>(base, mine, theirs), cards: things(base?.cards, mine.cards, theirs.cards, key) })

function card(base: Card | undefined, mine: Card, theirs: Card): Card {
  if (!mine.gone && !theirs.gone) return fields(base, mine, theirs)
  // back again, on the side that has it
  if (base?.gone && !(mine.gone && theirs.gone)) return mine.gone ? theirs : mine
  const [gone, other] = mine.gone ? [mine, theirs] : [theirs, mine]
  return { ...gone, order: gone.order ?? other.order, status: gone.status ?? other.status }
}

export function merge(base: Everything | undefined, mine: Everything, theirs: Everything): Everything {
  const [b, m, t] = [byKey(base?.cards, keys.cards), byKey(mine.cards, keys.cards), byKey(theirs.cards, keys.cards)]
  const all = [...new Set([...t.keys(), ...m.keys()])].map((k) => {
    const [here, there] = [m.get(k), t.get(k)]
    return here && there ? card(b.get(k), here, there) : (here ?? there)!
  })
  // a bought card is one card only
  const bought = new Set<string>()
  const once = (c: Card): Card => {
    if (!c.order || !bought.has(c.order)) { if (c.order) bought.add(c.order); return c }
    return { ...c, order: undefined }
  }
  const cards = all.map(once)
  const collections = things(base?.collections, mine.collections, theirs.collections, keys.collections)
  const there = new Set(collections.map(keys.collections)), used = new Set(cards.flatMap((c) => (c.gone ? [] : c.in ?? [])))
  const known = byKey([...(base?.collections ?? []), ...theirs.collections, ...mine.collections], keys.collections)
  return {
    collections: [...collections, ...[...known.values()].filter((c) => used.has(c.id) && !there.has(c.id))],
    cards,
    lists: things(base?.lists, mine.lists, theirs.lists, keys.lists, withCards(keys.listCards)),
    decks: things(base?.decks, mine.decks, theirs.decks, keys.decks, withCards(keys.deckCards)),
    links: things(base?.links, mine.links, theirs.links, keys.links),
  }
}

/** Things of this phone that are in the repository already, but under another id: its old id and the new one. */
export interface Renamed { collections: Map<string, string>; cards: Map<string, string>; lists: Map<string, string>; decks: Map<string, string> }

/**
 * Two phones may have made the same thing apart from each other. A card is the same when it is the same card of the same order. Only when a phone
 * joins (`joining`) are names compared: a collection or list with the same name is the same one, a deck only if the same cards are in it.
 */
export function recognise(mine: Everything, theirs: Everything, joining: boolean): { mine: Everything; renamed: Renamed } {
  function pairs<T extends { id: string }>(own: T[], others: T[], mark: (one: T) => string | undefined): Map<string, string> {
    const ids = new Set(others.map((o) => o.id)), ours = new Set(own.map((o) => o.id)), found = new Map<string, string>()
    const marked = new Map(others.flatMap((o) => { const m = mark(o); return m && !ours.has(o.id) ? [[m, o.id] as const] : [] }))
    for (const o of own) {
      const m = ids.has(o.id) ? undefined : mark(o), to = m && marked.get(m)
      if (to) { found.set(o.id, to); marked.delete(m) }
    }
    return found
  }
  const none = new Map<string, string>(), name = (o: { name: string }) => o.name.toLowerCase()
  const renamed: Renamed = {
    cards: pairs(mine.cards, theirs.cards, (c) => c.order),
    collections: joining ? pairs(mine.collections, theirs.collections, name) : none,
    lists: joining ? pairs(mine.lists, theirs.lists, name) : none,
    decks: joining ? pairs(mine.decks, theirs.decks, (d) => `${name(d)} ${d.cards.map((c) => `${keys.deckCards(c)} ${c.count}`).sort().join()}`) : none,
  }
  const rename = <T extends { id: string }>(all: T[], to: Map<string, string>) => all.map((o) => (to.has(o.id) ? { ...o, id: to.get(o.id)! } : o))
  return {
    renamed,
    mine: {
      ...mine,
      collections: rename(mine.collections, renamed.collections), lists: rename(mine.lists, renamed.lists), decks: rename(mine.decks, renamed.decks),
      cards: rename(mine.cards, renamed.cards).map((c) => (c.in && renamed.collections.has(c.in) ? { ...c, in: renamed.collections.get(c.in) } : c)),
    },
  }
}
