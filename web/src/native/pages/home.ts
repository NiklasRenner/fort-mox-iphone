/** Home: what your cards are worth, and your collections and lists. */
import type { ValuePoint } from '../../api/types'
import { ownedSorters } from '../../lib/cardsView'
import type { OwnedRow } from '../../lib/collectionFilter'
import * as collection from '../../phone/collection'
import { places } from '../../phone/places'
import { listed, listTile, sinceWhen, total, worthOf } from './lists'
import { ownedTile, type Tile } from './tiles'

/** A collection or a list, with the cards that came last. */
export interface Shelf {
  id: number
  name: string
  cards: number
  valueCents: number
  /** null for a list, and while there is nothing to compare with. */
  changeCents: number | null
  tiles: Tile[]
  /** How many tiles there would be with all its cards. */
  allTiles: number
}

export interface HomeView {
  cards: number
  valueCents: number
  /** Change of today's cards since a day about a month ago, or the first day with prices; null while there is nothing to compare with. */
  changeCents: number | null
  since: string | null
  history: ValuePoint[]
  collections: Shelf[]
  lists: Shelf[]
}

const ON_A_SHELF = 12

export async function home(): Promise<HomeView> {
  const [{ all, of }, history, known, onLists] = await Promise.all([collection.entriesByCollection(), collection.valueHistory(), places(), listed()])
  const s = await collection.summary(all)
  const newest = (rows: OwnedRow[]) => [...rows].sort(ownedSorters.added).slice(0, ON_A_SHELF)
  return {
    ...worthOf(s), since: sinceWhen(s), history,
    collections: await Promise.all(known.filter((p) => p.kind === 'collection').map(async ({ id, name }) => {
      const its = of.get(id) ?? [], sum = await collection.summary(its)
      return { id, name, ...worthOf(sum), tiles: newest(its).map(ownedTile), allTiles: its.length }
    })),
    lists: known.filter((p) => p.kind === 'list').map(({ id, name, cards }) => {
      const its = onLists.filter((l) => l.row.listId === id)
      return { id, name, cards, valueCents: total(its), changeCents: null, tiles: newest(its.map((l) => l.entry)).map((e) => listTile(its.find((l) => l.entry === e)!)), allTiles: its.length }
    }),
  }
}
