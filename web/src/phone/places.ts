/** Where cards can be: collections (each card you own is in one), lists of cards you want, and decks. */
import type { AnyFinish, DeckBoard, Finish } from '../api/types'
import { finishList, isFoil, listingFinish } from '../lib/finish'
import { addStep, placeStep } from './collection'
import { Refused, change, first, now, query, type Step } from './db'
import { hasCommander } from '../lib/formats'
import { addCardStep, boardOf, createStep, deckPrinting, touch } from './decks'

export type PlaceKind = 'collection' | 'list' | 'deck'
/** `led`: a deck of a format with a commander. */
export interface Place { kind: PlaceKind; id: number; name: string; cards: number; led: boolean }

const TABLE = { collection: 'collection', list: 'card_list', deck: 'deck' } as const
const UNNAMED = { collection: 'New collection', list: 'New list', deck: 'Untitled deck' } as const

/** Collections and lists in the order you made them, the deck you changed last first. */
export async function places(): Promise<Place[]> {
  const rows = await query<Omit<Place, 'led'> & { format: string | null }>(`
  SELECT 'collection' AS kind, id, name, (SELECT COUNT(*) FROM placed_item WHERE collection_id = c.id) AS cards, NULL AS format FROM collection c
  UNION ALL SELECT 'list', id, name, (SELECT COALESCE(SUM(quantity), 0) FROM list_card WHERE list_id = l.id), NULL FROM card_list l
  UNION ALL SELECT * FROM (
    SELECT 'deck', id, name, (SELECT COALESCE(SUM(quantity), 0) FROM deck_card WHERE deck_id = d.id AND board <> 'maybe'), format FROM deck d ORDER BY updated_at DESC, id DESC)`)
  return rows.map(({ format, ...p }) => ({ ...p, led: format !== null && hasCommander(format) }))
}

export async function place(kind: PlaceKind, id: number): Promise<{ id: number; name: string; cover: number | null }> {
  const found = await first<{ id: number; name: string; cover: number | null }>(`SELECT id, name, ${kind === 'deck' ? 'NULL AS cover' : 'cover'} FROM ${TABLE[kind]} WHERE id = :id`, { id })
  if (!found) throw new Refused(`This ${kind} is gone`)
  return found
}

export async function makePlace(kind: PlaceKind, name: string): Promise<{ id: number }> {
  const [made] = await change([kind === 'deck' ? createStep(name) : {
    sql: `INSERT INTO ${TABLE[kind]} (name, created_at) VALUES (:name, :now)`, params: { name: name.trim() || UNNAMED[kind], now: now() },
  }])
  return { id: made.row }
}

export async function renamePlace(kind: PlaceKind, id: number, name: string): Promise<void> {
  if (name.trim()) await change([{ sql: `UPDATE ${TABLE[kind]} SET name = :name WHERE id = :id`, params: { id, name: name.trim() } }, ...(kind === 'deck' ? [touch(id)] : [])])
}

/** The card whose art lies behind the page of a collection or list. */
export async function coverPlace(kind: PlaceKind, id: number, idProduct: number): Promise<void> {
  if (kind !== 'deck') await change([{ sql: `UPDATE ${TABLE[kind]} SET cover = :idProduct WHERE id = :id`, params: { id, idProduct } }])
}

/** A collection's cards go to another one first. Deleting a list or a deck leaves the cards you own alone. */
export async function deletePlace(kind: PlaceKind, id: number, cardsTo?: number): Promise<void> {
  if (kind === 'collection') {
    if (cardsTo === undefined || cardsTo === id) throw new Refused('Its cards need another collection to be in')
    await place(kind, cardsTo)
  }
  await change([
    // also of the copies that are gone, which still say where they were
    ...(kind === 'collection' ? [{
      sql: `INSERT OR REPLACE INTO copy_place SELECT c.no, :to FROM copy c LEFT JOIN copy_place p ON p.copy_no = c.no
            WHERE COALESCE(p.collection_id, (SELECT MIN(id) FROM collection)) = :id`, params: { id, to: cardsTo },
    }] : []),
    { sql: `DELETE FROM ${TABLE[kind]} WHERE id = :id`, params: { id } },
  ])
}

// ----- changes you can take back -----

export interface Changed {
  /** How many cards it was. */
  count: number
  /** For `undo`. */
  undo: string
}

const changed = (count: number, undo: Step[]): Changed => ({ count, undo: JSON.stringify(undo) })
export async function undo(change_: string): Promise<void> { await change(JSON.parse(change_) as Step[]) }

const ROWS = {
  list: { table: 'list_card', of: 'list_id', columns: ['id', 'list_id', 'id_product', 'any_printing', 'finish', 'quantity', 'added_at'] },
  deck: { table: 'deck_card', of: 'deck_id', columns: ['id', 'deck_id', 'board', 'scryfall_id', 'finish', 'quantity', 'added_at'] },
} as const

/** Puts a list or deck back as it is now. */
async function asItIs(kind: 'list' | 'deck', id: number): Promise<Step[]> {
  const { table, of, columns } = ROWS[kind]
  const [{ rows }] = await query<{ rows: string }>(
    `SELECT json_group_array(json_array(${columns.join()})) AS rows FROM ${table} WHERE ${of} = :id`, { id })
  return [
    { sql: `DELETE FROM ${table} WHERE ${of} = :id`, params: { id } },
    { sql: `INSERT INTO ${table} (${columns.join()}) SELECT ${columns.map((_, i) => `value ->> ${i}`).join()} FROM json_each(:rows)`, params: { rows } },
  ]
}

const among = '(SELECT value FROM json_each(:nos))'

/** Copies of yours go to another collection. */
export async function moveCards(nos: number[], to: number): Promise<Changed> {
  await place('collection', to)
  const were = await query<{ collectionId: number; nos: string }>(
    `SELECT collection_id, GROUP_CONCAT(id) AS nos FROM placed_item WHERE id IN ${among} GROUP BY collection_id`, { nos })
  const move = (nos: number[], to: number): Step => ({ sql: `INSERT OR REPLACE INTO copy_place SELECT value, :to FROM json_each(:nos)`, params: { nos, to } })
  await change([move(nos, to)])
  return changed(nos.length, were.map((w) => move(w.nos.split(',').map(Number), w.collectionId)))
}

/** Copies you no longer have, or rows of a list or of a deck. */
export async function removeCards(kind: PlaceKind, nos: number[]): Promise<Changed> {
  if (kind === 'collection') {
    await change([{ sql: `UPDATE copy SET gone_at = :now WHERE gone_at IS NULL AND no IN ${among}`, params: { nos, now: now() } }])
    return changed(nos.length, [{ sql: `UPDATE copy SET gone_at = NULL WHERE no IN ${among}`, params: { nos } }])
  }
  const { table, of } = ROWS[kind]
  const from = await query<{ id: number; cards: number }>(`SELECT ${of} AS id, SUM(quantity) AS cards FROM ${table} WHERE id IN ${among} GROUP BY 1`, { nos })
  const back = (await Promise.all(from.map((f) => asItIs(kind, f.id)))).flat()
  await change([{ sql: `DELETE FROM ${table} WHERE id IN ${among}`, params: { nos } }, ...(kind === 'deck' ? from.map((f) => touch(f.id)) : [])])
  return changed(from.reduce((n, f) => n + f.cards, 0), back)
}

/** Cards of one deck go to another part of it. */
export async function moveInDeck(deck: number, nos: number[], board: DeckBoard): Promise<Changed> {
  board = await boardOf(deck, board)
  const back = await asItIs('deck', deck)
  const rows = await query<{ scryfallId: string; finish: Finish; quantity: number }>(
    `SELECT scryfall_id, finish, quantity FROM deck_card WHERE deck_id = :deck AND board <> :board AND id IN ${among}`, { deck, nos, board })
  await change([
    { sql: `DELETE FROM deck_card WHERE deck_id = :deck AND board <> :board AND id IN ${among}`, params: { deck, nos, board } },
    ...rows.map((r) => addCardStep(deck, board, r.scryfallId, r.finish, r.quantity)), touch(deck),
  ])
  return changed(rows.reduce((n, r) => n + r.quantity, 0), back)
}

export interface CardToAdd {
  idProduct: number
  /** "any" only on a list. */
  finish: AnyFinish
  quantity: number
  /** On a list: whichever printing. */
  anyPrinting: boolean
  /** For a card you own. */
  condition?: string
  unitPriceCents?: number
  /** For a deck. */
  board?: DeckBoard
}

/** `got`: rows of a list that these cards were on; they leave it. */
export async function addCards(kind: PlaceKind, id: number, cards: CardToAdd[], got: number[] = []): Promise<Changed> {
  await place(kind, id)
  cards = await fitting(cards)
  const steps: Step[] = [], added: number[] = []
  const back = kind === 'collection' ? [] : await asItIs(kind, id)
  for (const c of cards) {
    if (kind === 'collection') {
      const step = steps.push(addStep({ ...c, foil: isFoil(c.finish) })) - 1
      added.push(step)
      steps.push(placeStep({ step }, c.quantity, id))
    } else if (kind === 'list') steps.push(await listStep(id, c))
    else {
      const printing = await deckPrinting(c.idProduct, c.finish === 'any' ? undefined : c.finish)
      steps.push(addCardStep(id, await boardOf(id, c.board ?? 'main'), printing.id, printing.finish, Math.max(1, c.quantity)))
    }
  }
  if (kind === 'deck') steps.push(touch(id))
  if (got.length) {
    const lists = await query<{ id: number }>(`SELECT DISTINCT list_id AS id FROM list_card WHERE id IN ${among}`, { nos: got })
    for (const l of lists) back.push(...(await asItIs('list', l.id)))
    steps.push({ sql: `DELETE FROM list_card WHERE id IN ${among}`, params: { nos: got } })
  }
  const done = await change(steps)
  const nos = added.flatMap((i) => Array.from({ length: done[i].count }, (_, n) => done[i].row - n))
  if (nos.length) back.push({ sql: `UPDATE copy SET gone_at = :now WHERE no IN ${among}`, params: { nos, now: now() } })
  return changed(cards.reduce((n, c) => n + Math.max(1, c.quantity), 0), back)
}

/** Each in a finish that its listing comes in: asked for foil, a card that is only etched is etched. */
async function fitting(cards: CardToAdd[]): Promise<CardToAdd[]> {
  const known = new Map((await query<{ id: number; finish: string | null; finishes: string | null }>(`
    SELECT p.id_product AS id, p.finish, sc.finishes FROM product p LEFT JOIN scryfall_card sc ON sc.id = COALESCE(p.printing_id, p.scryfall_id)
    WHERE p.id_product IN ${among}`, { nos: cards.map((c) => c.idProduct) })).map((p) => [p.id, p]))
  return cards.map((c) => {
    const p = known.get(c.idProduct)
    if (!p) throw new Refused('Unknown card')
    const only = listingFinish(p.finish), comesIn: AnyFinish[] = only ? [only] : finishList(p.finishes)
    if (c.anyPrinting || c.finish === 'any' || !comesIn.length || comesIn.includes(c.finish)) return c
    return { ...c, finish: (c.finish === 'nonfoil' ? undefined : comesIn.find((f) => f !== 'nonfoil')) ?? comesIn[0] }
  })
}

/** A card that is on the list already in the same way just counts for more. */
async function listStep(list: number, c: CardToAdd): Promise<Step> {
  const same = c.anyPrinting ? await first<{ idProduct: number }>(`
    SELECT l.id_product FROM list_card l JOIN product p ON p.id_product = l.id_product
    WHERE l.list_id = :list AND l.any_printing = 1 AND l.finish = :finish AND p.oracle_id = (SELECT oracle_id FROM product WHERE id_product = :id)`,
  { list, finish: c.finish, id: c.idProduct }) : undefined
  return {
    sql: `INSERT INTO list_card (list_id, id_product, any_printing, finish, quantity, added_at) VALUES (:list, :product, :any, :finish, :quantity, :now)
          ON CONFLICT (list_id, id_product, any_printing, finish) DO UPDATE SET quantity = quantity + excluded.quantity`,
    params: { list, product: same?.idProduct ?? c.idProduct, any: c.anyPrinting, finish: c.finish, quantity: Math.max(1, c.quantity), now: now() },
  }
}

export interface ListRow { id: number; listId: number; idProduct: number; anyPrinting: boolean; finish: AnyFinish; quantity: number; addedAt: string }

/** What is on a list, or on any. */
export const listRows = async (list?: number): Promise<ListRow[]> =>
  (await query<ListRow>('SELECT * FROM list_card WHERE :list IS NULL OR list_id = :list ORDER BY id', { list })).map((r) => ({ ...r, anyPrinting: !!r.anyPrinting }))

/** The cheapest printing of cards, by one of their listings: normal and foil. */
export async function cheapest(ids: number[]): Promise<Map<number, { value: number | null; valueFoil: number | null }>> {
  const rows = await query<{ idProduct: number; value: number | null; valueFoil: number | null }>(`
    SELECT a.id_product, MIN(c.value) AS value, MIN(c.value_foil) AS value_foil
    FROM product a JOIN product b ON b.oracle_id = a.oracle_id AND b.is_mtg = 1 AND b.hidden = 0 JOIN current_price c ON c.id_product = b.id_product
    WHERE a.id_product IN ${among} GROUP BY a.id_product`, { nos: ids })
  return new Map(rows.map((r) => [r.idProduct, r]))
}

export const listLabel = (r: Pick<ListRow, 'finish'>) => ({ any: null, nonfoil: 'Normal', foil: 'Foil', etched: 'Etched foil' })[r.finish]
