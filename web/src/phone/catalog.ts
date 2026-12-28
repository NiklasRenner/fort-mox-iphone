/** Cards: search, the card page, tags, and how Cardmarket's listings are tied to Scryfall's printings. */
import type { CardDataOverview, CardDetail, CardDetails, CardFace, CardSummary, CardTag, LinkCandidate, LinkMethod, OwnedMatches, SearchResult, SearchSort } from '../api/types'
import { itemsForProduct, ownedByPrinting } from './collection'
import { MULTI, WUBRG, parseQuery, required, terms, type Field, type Node, type Term } from './cardQuery'
import { Refused, change, first, now, query, type Params } from './db'
import { linesForProduct } from './orders'

/** Card fields plus today's prices and values. */
const SUMMARY = `
  SELECT p.id_product, p.name, p.set_name, p.set_code, p.collector_number, p.rarity, p.released_at,
         p.oracle_id, p.match_type, p.image_normal, p.image_art_crop,
         cp.trend, cp.trend_foil, cp.low, cp.low_foil, cp.avg7, cp.avg7_foil, cp.trend_prev, cp.trend_foil_prev,
         cp.value, cp.value_foil, cp.value_prev, cp.value_foil_prev,
         p.link_method, p.link_certain, p.link_note, p.printing_id, p.finish, p.foil_treatment, p.image_back, p.artist
  FROM product p LEFT JOIN current_price cp ON cp.id_product = p.id_product`

const summaryRows = async (where: string, params: Params): Promise<CardSummary[]> =>
  (await query<CardSummary>(SUMMARY + where, params)).map((c) => ({ ...c, linkCertain: !!c.linkCertain }))

/** Hidden products (Art Series and the like) are left out of every list. */
export async function summaries(ids: Iterable<number>): Promise<Map<number, CardSummary>> {
  const wanted = [...new Set(ids)]
  const rows = wanted.length
    ? await summaryRows(' WHERE p.id_product IN (SELECT value FROM json_each(:ids)) AND p.hidden = 0', { ids: wanted }) : []
  return new Map(rows.map((c) => [c.idProduct, c]))
}

// ----- search -----

/** Which printing shows a card in "one per card": the newest with art, a link we're sure of, the oldest id. */
const REPRESENTATIVE = 'f.has_image DESC, f.released_at DESC, f.link_certain DESC, f.id_product'
/**
 * Terms that say the same for every printing of a card, so "one per card" can look at the card's representative row
 * alone. Not the name: a printing's flavor_name differs.
 */
const CARD_FIELDS: Field[] = ['type', 'text', 'manaValue', 'color', 'identity', 'function', 'legal', 'banned', 'restricted', 'gameChanger', 'ownedCard']

export interface Search { q?: string; unique?: boolean; sort?: SearchSort; reversed?: boolean; limit?: number; offset?: number }

/**
 * Listings of the same printing collapse to one row; `unique` collapses further to one row per card (for price sorts the
 * cheapest printing). Filters apply before collapsing, so "owned" shows each card by a printing you own. Price sorts
 * leave out cards without a price. Runs on the narrow table card_search; only the page's rows get the full summary.
 */
export async function search(s: Search): Promise<SearchResult> {
  const params: Params = { limit: Math.min(s.limit ?? 60, 2000), offset: Math.max(s.offset ?? 0, 0) }
  const { rows, order } = searchSql(s, params)
  const page = await query<{ idProduct: number; count: number }>(
    `SELECT id_product, COUNT(*) OVER () AS count FROM (${rows}) ORDER BY ${order}, id_product LIMIT :limit OFFSET :offset`, params)
  // a page past the end has no row to carry the count
  const count = page.length || !params.offset ? page[0]?.count ?? 0
    : (await first<{ n: number }>(`SELECT COUNT(*) AS n FROM (${rows})`, params))!.n
  const cards = await summaries(page.map((r) => r.idProduct))
  return { cards: page.flatMap((r) => cards.get(r.idProduct) ?? []), count }
}

function searchSql(s: Search, params: Params): { rows: string; order: string } {
  const root = parseQuery((s.q ?? '').trim())
  const all = terms(root)
  const uses = (field: Field) => all.some((t) => t.field === field)
  const sort = s.sort ?? 'NAME'
  const byPrice = sort === 'PRICE'
  const perListing = byPrice || uses('price') || uses('owned') || uses('copies')
  // best match first: the exact name, then names starting with the words, then a word in the name starting so
  const name = required(root, 'name').join(' ')
  if (name) params.bestName = name
  const bestMatch = name ? "lower(name) = :bestName DESC, lower(name) LIKE :bestName || '%' DESC, lower(name) LIKE '% ' || :bestName || '%' DESC, " : ''
  // what isn't known comes last, whichever way round
  const [up, down] = s.reversed ? ['DESC', 'ASC'] : ['ASC', 'DESC']
  const order = {
    NAME: `${s.reversed ? '' : bestMatch}name COLLATE NOCASE ${up}, released_at DESC`,
    PRICE: `price ${down}`,
    NEWEST: `released_at IS NULL, released_at ${down}`,
    SET: `set_name IS NULL, set_name COLLATE NOCASE ${up}, name COLLATE NOCASE`,
  }[sort]
  const filtered = `SELECT p.id_product, p.printing_key, p.listing_rank, p.oracle_id, p.name, p.released_at, p.has_image, p.link_certain, p.set_name, p.price
      FROM card_search p WHERE ${nodeSql(root, params)}${byPrice ? ' AND p.price IS NOT NULL' : ''}${perListing ? '' : ' AND p.listing_rank = 1'}`
  const perPrinting = !perListing ? filtered
    : `SELECT * FROM (SELECT f.*, ROW_NUMBER() OVER (PARTITION BY f.printing_key ORDER BY ${byPrice ? 'f.price ASC, ' : ''}f.listing_rank) AS pn
       FROM (${filtered}) f) WHERE pn = 1`
  if (!s.unique) return { rows: perPrinting, order }
  // deck:x shows each card by the printing the deck names, then as usual
  const [deck] = required(root, 'deck')
  if (deck !== undefined) params.deckShown = deck
  if (deck === undefined && all.every((t) => CARD_FIELDS.includes(t.field))) {
    return { rows: `${filtered} AND p.${byPrice ? 'price_rank' : 'card_rank'} = 1`, order }
  }
  const representative = (deck === undefined ? '' : `(${namedByDeck('f.printing_key')}) DESC, `)
    + (byPrice ? 'f.price ASC, f.released_at DESC, f.link_certain DESC, f.id_product' : REPRESENTATIVE)
  return {
    rows: `SELECT * FROM (SELECT f.*, ROW_NUMBER() OVER (PARTITION BY COALESCE(f.oracle_id, f.name) ORDER BY ${representative}) AS rn
           FROM (${perPrinting}) f) WHERE rn = 1`,
    order,
  }
}

/** Your listings that match, or those among some others, and which of them are the printing that a deck: term's deck names. */
export async function ownedMatches(q: string, among?: number[]): Promise<OwnedMatches> {
  const root = parseQuery(q.trim())
  const [deck] = required(root, 'deck')
  const params: Params = { deckShown: deck, among }
  const rows = await query<{ idProduct: number; preferred: number }>(
    `SELECT p.id_product, ${deck === undefined ? '0' : namedByDeck('p.printing_key')} AS preferred
     FROM card_search p WHERE p.id_product IN (SELECT ${among ? 'value FROM json_each(:among)' : 'id_product FROM owned_item'}) AND ${nodeSql(root, params)}`, params)
  return { ids: rows.map((r) => r.idProduct), preferred: rows.filter((r) => r.preferred).map((r) => r.idProduct) }
}

/** The query as one SQL condition, its values bound as :t0, :t1 ... */
function nodeSql(root: Node, params: Params): string {
  let next = 0
  // NOT over a NULL (no Scryfall data, no price) would drop the row: a negation keeps cards it can't judge
  const not = (condition: string) => `NOT COALESCE((${condition}), 0)`
  const sql = (n: Node): string => {
    if (n.kind === 'term') {
      const condition = termSql(n, params, `t${next++}`)
      return n.negated ? not(condition) : `(${condition})`
    }
    if (n.kind === 'not') return not(sql(n.node))
    return n.nodes.length ? `(${n.nodes.map(sql).join(n.kind === 'all' ? ' AND ' : ' OR ')})` : '1'
  }
  return sql(root)
}

function termSql(t: Term, params: Params, name: string): string {
  const bound = `:${name}`
  const contains = (column: string) => { params[name] = t.value; return `${column} LIKE '%' || ${bound} || '%'` }
  const is = (sql: string) => { params[name] = t.value; return sql }
  switch (t.field) {
    case 'name': return `${contains('p.name')} OR ${contains('p.flavor_name')}`
    case 'type': return contains('p.type_line')
    case 'text': return contains('p.oracle_text')
    case 'set': return is(setSql(t, bound))
    case 'rarity': return is(`p.rarity = ${bound}`)
    case 'owned': return `${t.value === 'y' ? '' : 'NOT '}EXISTS (SELECT 1 FROM owned_item oi WHERE oi.id_product = p.id_product)`
    case 'ownedCard': return `p.oracle_id IN (SELECT pr.oracle_id FROM owned_item oi JOIN product pr ON pr.id_product = oi.id_product
      WHERE pr.oracle_id IS NOT NULL)`
    case 'deck': return is(`p.oracle_id IN (SELECT sc.oracle_id FROM deck_card dc JOIN scryfall_card sc ON sc.id = dc.scryfall_id
      WHERE dc.board <> 'maybe' AND dc.deck_id IN ${deckIds(bound)})`)
    case 'copies': return compare('(SELECT COUNT(*) FROM owned_item oi WHERE oi.id_product = p.id_product)', t, params, name)
    case 'color': return colorSql('p.colors', t)
    case 'identity': return colorSql('p.color_identity', t)
    case 'manaValue': return compare('p.cmc', t, params, name)
    case 'price': return compare('p.price', t, params, name, 100) // cents
    case 'year': return compare('CAST(substr(p.released_at, 1, 4) AS INTEGER)', t, params, name)
    case 'function': return is(`p.oracle_id IN (SELECT oracle_id FROM card_tag WHERE tag = ${bound})`)
    // the parser only lets formats through that we know, so it can sit in the JSON path
    case 'legal': return `json_extract(p.legalities, '$.${t.value}') IN ('legal', 'restricted')`
    case 'banned': return `json_extract(p.legalities, '$.${t.value}') = 'banned'`
    case 'restricted': return `json_extract(p.legalities, '$.${t.value}') = 'restricted'`
    case 'gameChanger': return 'p.game_changer = 1'
  }
}

/**
 * A set's code means that set and no other; its listings that aren't linked have its name but no code. Otherwise s= is
 * the whole name and s: the start of a word in it, never the middle of a word, or "mps" would find Jumpstart.
 */
function setSql(t: Term, bound: string): string {
  const ofCode = `(SELECT x.set_name FROM card_search x WHERE x.set_code = ${bound} COLLATE NOCASE)`
  const spaced = (text: string) => `replace(replace(replace(${text}, '(', ' '), '-', ' '), '/', ' ')`
  const byName = t.op === '=' ? `p.set_name = ${bound} COLLATE NOCASE` : `' ' || ${spaced('p.set_name')} LIKE '% ' || ${spaced(bound)} || '%'`
  return `CASE WHEN EXISTS ${ofCode} THEN p.set_code = ${bound} COLLATE NOCASE OR p.set_name IN ${ofCode} ELSE ${byName} END`
}

/** The deck a deck: value names, by its name or its number. */
const deckIds = (bound: string) => `(SELECT d.id FROM deck d WHERE d.name = ${bound} COLLATE NOCASE OR CAST(d.id AS TEXT) = ${bound})`
const namedByDeck = (key: string) => `${key} IN (SELECT dc.scryfall_id FROM deck_card dc WHERE dc.deck_id IN ${deckIds(':deckShown')})`

function compare(column: string, t: Term, params: Params, name: string, scale = 1): string {
  if (t.op === '..') {
    const [low, high] = t.value.split('..')
    const parts: string[] = []
    if (low) { params[`${name}_lo`] = Number(low) * scale; parts.push(`${column} >= :${name}_lo`) }
    if (high) { params[`${name}_hi`] = Number(high) * scale; parts.push(`${column} <= :${name}_hi`) }
    return parts.join(' AND ')
  }
  params[name] = Number(t.value) * scale
  return `${column} ${t.op === '!=' ? '<>' : t.op} :${name}`
}

/** The column holds WUBRG letters in that order, '' for colourless. */
function colorSql(column: string, t: Term): string {
  if (t.value === MULTI) return `length(${column}) >= 2`
  if (!t.value || t.op === '=') return `${column} = '${t.value}'`
  const letters = [...WUBRG]
  return t.op === '>='
    ? letters.filter((c) => t.value.includes(c)).map((c) => `instr(${column}, '${c}') > 0`).join(' AND ')
    : [...letters.filter((c) => !t.value.includes(c)).map((c) => `instr(${column}, '${c}') = 0`), `${column} IS NOT NULL`].join(' AND ')
}

// ----- the card page -----

export async function card(idProduct: number): Promise<CardDetail> {
  const [found] = await summaryRows(' WHERE p.id_product = :id', { id: idProduct })
  if (!found) throw new Refused(`Unknown product ${idProduct}`)
  const [details, faces, printings, listings, purchases, owned, tags, ownedPrintings] = await Promise.all([
    scryfallDetails(idProduct), facesOf(idProduct), printingsOf(found.oracleId), listingsOf(found.printingId), linesForProduct(idProduct), itemsForProduct(idProduct),
    tagsOf(found.oracleId), ownedByPrinting(found.oracleId),
  ])
  return {
    card: found, details, faces, listings: listings.length ? listings : [found], printings: printings.length ? printings : [found], purchases, owned, tags,
    ownedPrintings,
  }
}

/** Every printing of a card, one listing each, newest first: Scryfall's own listing, else one that sells every finish. */
async function printingsOf(oracleId: string | null): Promise<CardSummary[]> {
  if (!oracleId) return []
  const rows = await summaryRows(` WHERE p.oracle_id = :oracle AND p.is_mtg = 1 AND p.hidden = 0
    ORDER BY p.released_at DESC, (p.link_method = 'CARDMARKET_ID') DESC, p.finish IS NOT NULL, p.id_product`, { oracle: oracleId })
  const shown = new Map<string | number, CardSummary>()
  for (const c of rows) if (!shown.has(c.printingId ?? c.idProduct)) shown.set(c.printingId ?? c.idProduct, c)
  const newest = (c: CardSummary) => c.releasedAt ?? ''
  return [...shown.values()].sort((a, b) => (newest(a) === newest(b) ? a.idProduct - b.idProduct : newest(a) < newest(b) ? 1 : -1))
}

/** Every Cardmarket listing of one printing: usually one, more when a set is sold by finish. */
async function listingsOf(printingId: string | null): Promise<CardSummary[]> {
  if (!printingId) return []
  return summaryRows(` WHERE p.printing_id = :printing AND p.hidden = 0
    ORDER BY CASE COALESCE(p.finish, '') WHEN '' THEN 0 WHEN 'nonfoil' THEN 1 WHEN 'foil' THEN 2 WHEN 'etched' THEN 3 ELSE 4 END, p.id_product`,
  { printing: printingId })
}

async function scryfallDetails(idProduct: number): Promise<CardDetails> {
  return await first<CardDetails>(`
    SELECT mana_cost, type_line, oracle_text, flavor_text, flavor_name, stats, artist, image_large, image_back, finishes, layout, frame_effects,
           promo, full_art, scryfall_uri, cardmarket_uri, set_name, collector_number, legalities, COALESCE(game_changer, 0) AS game_changer,
           -- a single-faced card's printed back
           CASE WHEN image_back IS NULL AND card_back_id IS NOT NULL
                THEN 'https://backs.scryfall.io/large/' || substr(card_back_id, 1, 1) || '/' || substr(card_back_id, 2, 1) || '/' || card_back_id || '.jpg'
           END AS card_back
    FROM scryfall_card WHERE id = (SELECT scryfall_id FROM product WHERE id_product = :id)`, { id: idProduct }) ?? {}
}

const facesOf = (idProduct: number) => query<CardFace>(`
  SELECT name, flavor_name, mana_cost, type_line, stats, oracle_text, flavor_text FROM card_face
  WHERE card_id = (SELECT scryfall_id FROM product WHERE id_product = :id) ORDER BY place`, { id: idProduct })

/** What cards do, in the order of card-tags.txt. */
const labels = async () => ((await first<{ value: string }>("SELECT value FROM app_state WHERE key = 'tags.labels'"))?.value ?? '').split(',').filter(Boolean)

async function tagsOf(oracleId: string | null): Promise<string[]> {
  if (!oracleId) return []
  const [order, has] = await Promise.all([labels(), query<{ tag: string }>('SELECT tag FROM card_tag WHERE oracle_id = :oracle', { oracle: oracleId })])
  return order.filter((l) => has.some((h) => h.tag === l))
}

export async function cardTags(): Promise<CardTag[]> {
  const [order, counts] = await Promise.all([labels(), query<{ tag: string; n: number }>('SELECT tag, COUNT(*) AS n FROM card_tag GROUP BY tag')])
  return order.map((name) => ({ name, cards: counts.find((c) => c.tag === name)?.n ?? 0 }))
}

/** A value to filter by, and its name for people. */
export interface Named { value: string; name: string }
export interface CardSet { code: string; name: string; year: string }

/** Every set there are cards of, newest first. */
export async function cardSets(): Promise<CardSet[]> {
  return query<CardSet>(`
    SELECT set_code AS code, MAX(set_name) AS name, substr(MIN(released_at), 1, 4) AS year FROM card_search
    WHERE set_code IS NOT NULL AND set_name IS NOT NULL AND released_at IS NOT NULL GROUP BY set_code ORDER BY MIN(released_at) DESC, name`)
}

// ----- links -----

export async function cardData(): Promise<CardDataOverview> {
  const [methods, expansions] = await Promise.all([
    query<{ method: LinkMethod; certain: number; products: number; owned: number }>(`
      SELECT link_method AS method, MIN(link_certain) AS certain, COUNT(*) AS products, SUM(id_product IN (SELECT id_product FROM owned_item)) AS owned
      FROM product WHERE is_mtg = 1 AND hidden = 0 GROUP BY link_method`),
    query<CardDataOverview['expansions'][number]>(`
      SELECT e.id_expansion, e.name, e.anchor_set_code, e.anchor_set_name, e.anchor_method, e.coverage, e.products,
             SUM(p.link_method = 'CARDMARKET_ID') AS exact, SUM(p.link_method = 'MANUAL') AS manual,
             SUM(p.link_method IN ('SAME_NUMBER', 'FREED_PRINTING', 'OTHER_LISTING', 'SPECIAL_FOIL', 'WITHDRAWN')) AS same_number,
             SUM(p.link_method = 'SAME_SET') AS same_set, SUM(p.link_method = 'TWIN_SET') AS twin_set, SUM(p.link_method = 'NAME_ONLY') AS name_only,
             SUM(p.link_method = 'NONE') AS none, SUM(o.id_product IS NOT NULL) AS owned,
             SUM(o.id_product IS NOT NULL AND NOT p.link_certain) AS owned_uncertain
      FROM cm_expansion e
      JOIN product p ON p.id_expansion = e.id_expansion AND p.is_mtg = 1 AND p.hidden = 0
      LEFT JOIN (SELECT DISTINCT id_product FROM owned_item) o ON o.id_product = p.id_product
      GROUP BY e.id_expansion ORDER BY owned_uncertain DESC, (COUNT(*) - SUM(p.link_certain)) DESC, e.id_expansion`),
  ])
  return {
    methods: methods.map((m) => ({ ...m, certain: !!m.certain })),
    expansions,
  }
}

/** Listings of an expansion; without one, your own cards that aren't linked for certain. */
export async function cardDataProducts(expansion?: number, uncertain = true): Promise<CardSummary[]> {
  const rows = await query<{ idProduct: number }>(`SELECT id_product FROM product WHERE hidden = 0 AND ${expansion === undefined
    ? 'id_product IN (SELECT id_product FROM owned_item)' : 'id_expansion = :expansion AND is_mtg = 1'}
    ${uncertain || expansion === undefined ? 'AND NOT link_certain' : ''} ORDER BY name LIMIT 1000`, { expansion })
  return [...(await summaries(rows.map((r) => r.idProduct))).values()].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
}

/** Printings a listing could be: the same front-face name. */
export async function linkCandidates(idProduct: number): Promise<LinkCandidate[]> {
  const rows = await query<LinkCandidate>(`
    SELECT id, name, set_name, set_code, collector_number, released_at, image_normal, promo, border_color, cardmarket_id
    FROM scryfall_card WHERE match_name = (SELECT listing_name(COALESCE(cp.name, p.name)) FROM product p
      LEFT JOIN cm_product cp ON cp.id_product = p.id_product WHERE p.id_product = :id) AND kind <> 'ART_SERIES'
    ORDER BY released_at, set_code, CAST(collector_number AS INTEGER), collector_number LIMIT 300`, { id: idProduct })
  return rows.map((c) => ({ ...c, promo: !!c.promo }))
}

/** Ties a listing to the printing you picked, or with null undoes that. The next link run applies it. */
export async function pinLink(idProduct: number, scryfallId: string | null, note?: string): Promise<void> {
  if (!scryfallId) {
    await change([{ sql: 'DELETE FROM link_override WHERE id_product = :id', params: { id: idProduct } }])
    return
  }
  if (!await first('SELECT id FROM scryfall_card WHERE id = :id', { id: scryfallId })) throw new Refused('Unknown Scryfall card')
  await change([{
    sql: `INSERT INTO link_override (id_product, scryfall_id, note, created_at) VALUES (:id, :card, :note, :now)
          ON CONFLICT (id_product) DO UPDATE SET scryfall_id = excluded.scryfall_id, note = excluded.note, created_at = excluded.created_at`,
    params: { id: idProduct, card: scryfallId, note: note?.trim() || null, now: now() },
  }])
}
