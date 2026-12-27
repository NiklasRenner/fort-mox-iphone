/** Everything of yours that goes in the cloud backup: read from this phone's database, and changed there to what came out of a merge. */
import { giveKeys, linkSteps } from '../bought'
import { change, first, now, query, type Step } from '../db'
import { keys, read, write, type Card, type Collection, type Deck, type DeckCard, type Everything, type Link, type List, type ListCard } from './format'
import type { Renamed } from './merge'

/** Rows as they are written: nothing for what is missing. */
const full = <T>(rows: object[]) => rows.map((r) => Object.fromEntries(Object.entries(r).filter(([, v]) => v !== null))) as T[]
const without = <T extends object, K extends keyof T>(one: T, field: K): Omit<T, K> => { const { [field]: left, ...rest } = one; void left; return rest }
const FIRST = '(SELECT MIN(id) FROM collection)'

/** What this phone had changed when it was read. `apply` refuses when it has changed more since. */
interface Moment { since: string; changes: number }
const CHANGES = 'SELECT COUNT(*) FROM done_change WHERE done_at >= :since'

export async function mine(): Promise<Everything & { at: Moment }> {
  await giveKeys()
  const at = (await first<Moment>("SELECT since, (SELECT COUNT(*) FROM done_change WHERE done_at >= since) AS changes FROM (SELECT DATETIME('now', '-1 hour') AS since)"))!
  const [collections, cards, lists, onLists, decks, inDecks, links] = await Promise.all([
    query<object>('SELECT uid AS id, name, cover, created_at AS created FROM collection'),
    query<object>(`SELECT c.id, id_product AS product, gone_at AS gone, k.key AS "order", k.status, NULLIF(foil, 0) AS foil, condition, language, unit_price_cents AS paid,
                  acquired_on AS got, added_at AS added, note, NULLIF(for_trade, 0) AS trade, l.uid AS "in"
           FROM copy c LEFT JOIN copy_order k ON k.copy_no = c.no LEFT JOIN copy_place p ON p.copy_no = c.no LEFT JOIN collection l ON l.id = COALESCE(p.collection_id, ${FIRST})`),
    query<{ no: number }>('SELECT id AS no, uid AS id, name, cover, created_at AS created FROM card_list'),
    query<{ no: number }>('SELECT list_id AS no, id_product AS product, NULLIF(any_printing, 0) AS "any", finish, quantity AS count, added_at AS added FROM list_card'),
    query<{ no: number }>('SELECT d.id AS no, u.uid AS id, name, format, description AS about, created_at AS created, updated_at AS updated FROM deck d JOIN deck_uid u ON u.deck_id = d.id'),
    query<{ no: number }>('SELECT deck_id AS no, board, scryfall_id AS card, finish, quantity AS count, added_at AS added FROM deck_card'),
    query<object>('SELECT id_product AS product, scryfall_id AS card, note, created_at AS created FROM link_override'),
  ])
  const holding = (all: { no: number }[], cards: { no: number }[]) => {
    const of = Map.groupBy(cards, (c) => c.no)
    return all.map(({ no, ...one }) => ({ ...one, cards: full((of.get(no) ?? []).map((c) => without(c, 'no'))) }))
  }
  // through the files and back, so that it can be compared with what came from there
  const all = read(write({
    collections: full<Collection>(collections), cards: full<Card>(cards), links: full<Link>(links),
    lists: full<List>(holding(lists, onLists)), decks: full<Deck>(holding(decks, inDecks)),
  }))
  return { ...all, at }
}

/** Rows for json_each. */
const rows = (all: object[]) => ({ rows: JSON.stringify(all) })
const pick = (fields: string) => fields.split(' ').map((f) => `value ->> '${f}'`).join()

/**
 * Makes this phone's `was` into `to`. Only what differs is touched. `removing` also takes away what `to` doesn't have: without it a card that is
 * missing there stays, see merge.ts.
 */
export async function apply(was: Everything, to: Everything, renamed: Renamed, at: Moment, more: Step[], removing = false): Promise<void> {
  const changed = <T extends object>(before: T[], after: T[], key: (one: T) => string) => {
    const old = new Map(before.map((o) => [key(o), JSON.stringify(o)]))
    return after.filter((o) => old.get(key(o)) !== JSON.stringify(o))
  }
  const left = <T>(before: T[], after: T[], key: (one: T) => string) => {
    const here = new Set(after.map(key))
    return before.map(key).filter((k) => !here.has(k))
  }
  const rename = (table: string, ids: Map<string, string>, column = 'uid'): Step[] => (ids.size ? [{
    sql: `UPDATE ${table} SET ${column} = value ->> 1 FROM json_each(:rows) WHERE ${table}.${column} = value ->> 0`, params: rows([...ids]),
  }] : [])
  const some = (all: unknown[], ...steps: Step[]) => (all.length ? steps : [])

  const collections = changed(was.collections, to.collections, keys.collections), noCollections = left(was.collections, to.collections, keys.collections)
  const cards = changed(was.cards, to.cards, keys.cards), here = cards.filter((c) => !c.gone), gone = cards.filter((c) => c.gone)
  const noCards = removing ? left(was.cards, to.cards, keys.cards) : []
  const lists = changed(was.lists, to.lists, keys.lists), noLists = left(was.lists, to.lists, keys.lists)
  const decks = changed(was.decks, to.decks, keys.decks), noDecks = left(was.decks, to.decks, keys.decks)
  const links = changed(was.links, to.links, keys.links), noLinks = left(was.links, to.links, keys.links)
  const flat = <C extends object>(all: { id: string; cards: C[] }[]) => rows(all.flatMap((o) => o.cards.map((c) => ({ of: o.id, ...c }))))
  const ids = (all: { id: string }[]) => ({ ids: all.map((o) => o.id) })
  const among = '(SELECT value FROM json_each(:ids))'
  // which copy has which key can have moved about, and a key may be there only once
  const lostKeys: Step = { sql: `DELETE FROM copy_order WHERE copy_no IN (SELECT no FROM copy WHERE id IN ${among})`, params: ids(cards) }

  await change([
    { sql: `INSERT INTO cloud (key, value) SELECT 'late', NULL WHERE (${CHANGES}) <> :changes`, params: { ...at } },
    ...rename('collection', renamed.collections), ...rename('card_list', renamed.lists), ...rename('deck_uid', renamed.decks), ...rename('copy', renamed.cards, 'id'),
    ...some(collections, {
      sql: `INSERT INTO collection (uid, name, cover, created_at) SELECT ${pick('id name cover created')} FROM json_each(:rows) WHERE 1
            ON CONFLICT (uid) DO UPDATE SET name = excluded.name, cover = excluded.cover, created_at = excluded.created_at`, params: rows(collections),
    }),
    ...some(noCards, { sql: `DELETE FROM scan WHERE copy_no IN (SELECT no FROM copy WHERE id IN ${among})`, params: { ids: noCards } },
      { sql: `DELETE FROM copy WHERE id IN ${among}`, params: { ids: noCards } }),
    ...some(cards, lostKeys),
    ...some(here, {
      sql: `INSERT INTO copy (id, id_product, foil, condition, language, unit_price_cents, acquired_on, added_at, note, for_trade)
            SELECT value ->> 'id', value ->> 'product', COALESCE(value ->> 'foil', 0), ${pick('condition language paid got added note')}, COALESCE(value ->> 'trade', 0) FROM json_each(:rows) WHERE 1
            ON CONFLICT (id) DO UPDATE SET id_product = excluded.id_product, foil = excluded.foil, condition = excluded.condition, language = excluded.language,
              unit_price_cents = excluded.unit_price_cents, acquired_on = excluded.acquired_on, added_at = excluded.added_at, note = excluded.note, for_trade = excluded.for_trade, gone_at = NULL`,
      params: rows(here),
    }, {
      sql: `INSERT OR REPLACE INTO copy_place (copy_no, collection_id) SELECT c.no, COALESCE(l.id, ${FIRST})
            FROM json_each(:rows) JOIN copy c ON c.id = value ->> 'id' LEFT JOIN collection l ON l.uid = value ->> 'in'`,
      params: rows(here.map((c) => ({ id: c.id, in: c.in }))),
    }),
    ...some(gone, {
      // of a card that this phone never had, only what the backup needs
      sql: `INSERT INTO copy (id, id_product, condition, acquired_on, added_at, gone_at) SELECT value ->> 'id', value ->> 'product', 'EX', value ->> 'gone', value ->> 'gone', value ->> 'gone' FROM json_each(:rows) WHERE 1
            ON CONFLICT (id) DO UPDATE SET gone_at = excluded.gone_at`, params: rows(gone),
    }),
    ...some(cards, {
      sql: "INSERT INTO copy_order (copy_no, key, status) SELECT c.no, value ->> 'order', value ->> 'status' FROM json_each(:rows) JOIN copy c ON c.id = value ->> 'id' WHERE value ->> 'order' IS NOT NULL",
      params: rows(cards.map(({ id, order, status }) => ({ id, order, status }))),
    }),
    // cards that are gone may still say they were in it
    ...some(noCollections, {
      sql: `DELETE FROM copy_place WHERE collection_id IN (SELECT id FROM collection WHERE uid IN ${among})`, params: { ids: noCollections },
    }, { sql: `DELETE FROM collection WHERE uid IN ${among}`, params: { ids: noCollections } }),

    ...some(noLists, { sql: `DELETE FROM card_list WHERE uid IN ${among}`, params: { ids: noLists } }),
    ...some(lists, {
      sql: `INSERT INTO card_list (uid, name, cover, created_at) SELECT ${pick('id name cover created')} FROM json_each(:rows) WHERE 1
            ON CONFLICT (uid) DO UPDATE SET name = excluded.name, cover = excluded.cover, created_at = excluded.created_at`,
      params: rows(lists.map((l) => without(l, 'cards'))),
    }, { sql: `DELETE FROM list_card WHERE list_id IN (SELECT id FROM card_list WHERE uid IN ${among})`, params: ids(lists) }, {
      sql: `INSERT INTO list_card (list_id, id_product, any_printing, finish, quantity, added_at)
            SELECT l.id, value ->> 'product', COALESCE(value ->> 'any', 0), ${pick('finish count added')} FROM json_each(:rows) JOIN card_list l ON l.uid = value ->> 'of' ORDER BY value ->> 'added'`,
      params: flat<ListCard>(lists),
    }),

    ...some(noDecks, { sql: `DELETE FROM deck WHERE id IN (SELECT deck_id FROM deck_uid WHERE uid IN ${among})`, params: { ids: noDecks } }),
    ...decks.map((d) => without(d, 'cards')).flatMap((d): Step[] => (was.decks.some((o) => o.id === d.id) ? [{
      sql: 'UPDATE deck SET name = :name, format = :format, description = :about, created_at = :created, updated_at = :updated WHERE id = (SELECT deck_id FROM deck_uid WHERE uid = :id)',
      params: { about: null, ...d },
    }] : [
      { sql: 'INSERT INTO deck (name, format, description, created_at, updated_at) VALUES (:name, :format, :about, :created, :updated)', params: { about: null, ...d } },
      { sql: 'UPDATE deck_uid SET uid = :id WHERE deck_id = (SELECT MAX(id) FROM deck)', params: { id: d.id } },
    ])),
    ...some(decks, { sql: `DELETE FROM deck_card WHERE deck_id IN (SELECT deck_id FROM deck_uid WHERE uid IN ${among})`, params: ids(decks) }, {
      sql: `INSERT INTO deck_card (deck_id, board, scryfall_id, finish, quantity, added_at)
            SELECT u.deck_id, ${pick('board card finish count added')} FROM json_each(:rows) JOIN deck_uid u ON u.uid = value ->> 'of' ORDER BY value ->> 'added'`,
      params: flat<DeckCard>(decks),
    }),

    ...some(noLinks, { sql: `DELETE FROM link_override WHERE id_product IN ${among}`, params: { ids: noLinks.map(Number) } }),
    ...some(links, { sql: `INSERT OR REPLACE INTO link_override (id_product, scryfall_id, note, created_at) SELECT ${pick('product card note created')} FROM json_each(:rows)`, params: rows(links) }),
    ...some([...cards, ...noCards], ...linkSteps.map((s) => ({ ...s, params: { now: now() } }))),
    ...more,
  ])
}
