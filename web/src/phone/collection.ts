/** Your cards. Every physical copy is a row of its own; the screens show equal copies as one item with a quantity. */
import type { CollectionEntry, CollectionItem, CollectionSummary, PendingView, ValuePoint } from '../api/types'
import { summaries } from './catalog'
import { change, now, query, today, type Step } from './db'
import { copyValue, copyValueSql, dates, fillGaps } from './prices'

/** Every copy has a condition; this is the one a copy gets when nobody said. */
const DEFAULT_CONDITION = 'EX'

/** What makes two copies equal. An item is known by the number of its first copy. */
const FACTS = 'id_product, foil, condition, language, unit_price_cents, acquired_on, source_order_line, note, added_at'
const ITEMS = `SELECT MIN(id) AS id, COUNT(*) AS quantity, ${FACTS} FROM owned_item`
/** The copies of the item that copy :id belongs to, first one first. */
const COPIES = `SELECT no FROM copy WHERE gone_at IS NULL AND (${FACTS}) IS (SELECT ${FACTS} FROM copy WHERE no = :id) ORDER BY no`

const items = async (where: string, order: string, params = {}): Promise<CollectionItem[]> =>
  (await query<CollectionItem>(`${ITEMS} ${where} GROUP BY ${FACTS} ORDER BY ${order}`, params)).map((i) => ({ ...i, foil: !!i.foil }))

export const itemsForProduct = (id: number) => items('WHERE id_product = :id', 'acquired_on, MIN(id)', { id })

/** Copies you own of each printing of a card, by Scryfall id, or "product:<id>" for a listing without a printing. */
export async function ownedByPrinting(oracleId: string | null): Promise<Record<string, number>> {
  if (!oracleId) return {}
  const rows = await query<{ printing: string; copies: number }>(`
    SELECT COALESCE(p.printing_id, 'product:' || p.id_product) AS printing, COUNT(*) AS copies
    FROM owned_item o JOIN product p ON p.id_product = o.id_product WHERE p.oracle_id = :oracle GROUP BY 1 ORDER BY 1`, { oracle: oracleId })
  return Object.fromEntries(rows.map((r) => [r.printing, r.copies]))
}

/** One row per printing and finish, worth the most first. */
export async function entries(): Promise<CollectionEntry[]> {
  const all = await items('', 'MIN(id)')
  const cards = await summaries(all.map((i) => i.idProduct))
  const groups = new Map<string, CollectionItem[]>()
  for (const i of all) {
    const key = `${i.idProduct} ${i.foil}`
    groups.set(key, [...(groups.get(key) ?? []), i])
  }
  const out: CollectionEntry[] = []
  for (const list of groups.values()) {
    const card = cards.get(list[0].idProduct)
    if (!card) continue
    const foil = list[0].foil
    const quantity = list.reduce((n, i) => n + i.quantity, 0)
    const priced = list.filter((i) => i.unitPriceCents !== null)
    const unit = copyValue(card.value, card.valueFoil, foil)
    out.push({
      card, foil, quantity,
      unitValueCents: unit,
      valueCents: unit === null ? null : unit * quantity,
      paidCents: priced.reduce((sum, i) => sum + i.unitPriceCents! * i.quantity, 0),
      pricedQuantity: priced.reduce((n, i) => n + i.quantity, 0),
      unitValuePrevCents: copyValue(card.valuePrev, card.valueFoilPrev, foil),
      itemIds: list.map((i) => i.id),
      copies: list.map(({ id, quantity, unitPriceCents, acquiredOn, addedAt }) => ({ id, quantity, unitPriceCents, acquiredOn, addedAt })),
    })
  }
  return out.sort((a, b) => (b.valueCents ?? 0) - (a.valueCents ?? 0))
}

export async function summary(): Promise<CollectionSummary> {
  const [all, { latest, previous }] = await Promise.all([entries(), dates('month')])
  const s = { cards: 0, uniquePrintings: all.length, valueCents: 0, paidCents: 0, pricedValueCents: 0, valuePrevCents: 0 }
  for (const e of all) {
    s.cards += e.quantity
    if (e.valueCents !== null) {
      s.valueCents += e.valueCents
      // gain only counts copies with both a purchase price and a value today
      s.paidCents += e.paidCents
      s.pricedValueCents += e.unitValueCents! * e.pricedQuantity
    }
    s.valuePrevCents += e.unitValuePrevCents !== null ? e.unitValuePrevCents * e.quantity : e.valueCents ?? 0
  }
  return { ...s, priceDate: latest, previousPriceDate: previous }
}

/** What today's collection was worth on each day; days without a price guide are estimated. */
export async function valueHistory(): Promise<ValuePoint[]> {
  // each step on its own (MATERIALIZED), or SQLite reads every price of every day instead of only your cards'
  const known = await query<{ date: string; valueCents: number }>(`
    WITH owned AS MATERIALIZED (SELECT id_product, foil, COUNT(*) AS n FROM owned_item GROUP BY id_product, foil),
         worth AS MATERIALIZED (
           SELECT pp.guide_date AS date, o.n * COALESCE(${copyValueSql('o.foil', 'pp.value', 'pp.value_foil')}, 0) AS cents
           FROM owned o CROSS JOIN product_price pp ON pp.id_product = o.id_product)
    SELECT date, SUM(cents) AS value_cents FROM worth GROUP BY date ORDER BY date`)
  return fillGaps(known, ['valueCents'])
}

// ----- changes -----

export interface NewItem {
  idProduct: number; quantity: number; foil: boolean; condition?: string | null; language?: string | null
  unitPriceCents?: number | null; acquiredOn?: string | null; note?: string | null
}

const REPEAT = '(WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 999) SELECT i FROM n)'

export function addStep(i: NewItem, addedAt = now()): Step {
  return {
    sql: `INSERT INTO copy (id_product, foil, condition, language, unit_price_cents, acquired_on, note, added_at)
          SELECT :product, :foil, :condition, :language, :price, :acquired, :note, :now FROM ${REPEAT} WHERE i <= :quantity`,
    params: {
      product: i.idProduct, foil: i.foil, condition: i.condition?.trim() || DEFAULT_CONDITION, language: i.language, price: i.unitPriceCents,
      acquired: i.acquiredOn || today(), note: i.note, now: addedAt, quantity: Math.max(1, i.quantity),
    },
  }
}

export async function addItem(i: NewItem): Promise<{ id: number }> {
  const [done] = await change([addStep(i)])
  return { id: done.row - done.count + 1 }
}

export interface ItemChange { quantity: number; condition?: string | null; note?: string | null }

/** Copies you take off the list are marked gone, not erased. Without a condition a copy keeps the one it has. */
export async function updateItem(id: number, i: ItemChange): Promise<void> {
  await change([
    { sql: `UPDATE copy SET gone_at = :now WHERE no IN (${COPIES} LIMIT -1 OFFSET :quantity)`, params: { id, quantity: i.quantity, now: now() } },
    {
      sql: `INSERT INTO copy (${FACTS}, for_trade, off_list) SELECT ${FACTS}, for_trade, off_list FROM copy, ${REPEAT}
            WHERE no = :id AND i <= :quantity - (SELECT COUNT(*) FROM (${COPIES}))`,
      params: { id, quantity: i.quantity },
    },
    {
      sql: `UPDATE copy SET condition = COALESCE(NULLIF(TRIM(:condition), ''), condition), note = :note WHERE no IN (${COPIES})`,
      params: { id, condition: i.condition, note: i.note },
    },
  ])
}

export async function deleteItem(id: number): Promise<void> {
  await change([{ sql: `UPDATE copy SET gone_at = :now WHERE no IN (${COPIES})`, params: { id, now: now() } }])
}

// ----- bought cards that wait for a yes or no -----

/** Lines of imported orders that aren't in the collection yet; without files, of every order. */
const PENDING = `
  FROM order_line l
  JOIN purchase_order o ON o.order_id = l.order_id
  JOIN product p ON p.id_product = l.id_product AND p.is_mtg = 1 AND p.hidden = 0
  WHERE l.kind = 'SINGLE' AND l.collection_status IS NULL AND o.status IS NULL
    AND (:files IS NULL OR o.source_file_id IN (SELECT value FROM json_each(:files)))`

const filesParam = (ids?: number[]) => ({ files: ids?.length ? ids : null })

export async function pending(sourceFileIds?: number[]): Promise<PendingView> {
  const lines = await query<PendingView['preview'][number]>(`
    SELECT l.id, l.id_product, l.name, l.expansion, l.quantity, l.foil, l.unit_price_cents, o.purchased_at
    ${PENDING} ORDER BY o.purchased_at DESC, l.line_no`, filesParam(sourceFileIds))
  return {
    lines: lines.length,
    cards: lines.reduce((n, l) => n + l.quantity, 0),
    preview: lines.slice(0, 60).map((l) => ({ ...l, foil: !!l.foil })),
  }
}

export async function acceptPending(sourceFileIds?: number[]): Promise<{ added: number }> {
  const files = filesParam(sourceFileIds)
  const [, lines] = await change([
    {
      sql: `INSERT INTO copy (id_product, foil, condition, language, unit_price_cents, acquired_on, source_order_line, added_at)
            SELECT l.id_product, l.foil, COALESCE(l.condition, '${DEFAULT_CONDITION}'), l.language, l.unit_price_cents,
                   SUBSTR(o.purchased_at, 1, 10), l.id, :now ${PENDING.replace('FROM order_line l', `FROM order_line l JOIN ${REPEAT} ON i <= l.quantity`)}`,
      params: { ...files, now: now() },
    },
    { sql: `UPDATE order_line SET collection_status = 'ADDED' WHERE id IN (SELECT l.id ${PENDING})`, params: files },
  ])
  return { added: lines.count }
}

export async function declinePending(sourceFileIds?: number[]): Promise<{ declined: number }> {
  const [done] = await change([
    { sql: `UPDATE order_line SET collection_status = 'DECLINED' WHERE id IN (SELECT l.id ${PENDING})`, params: filesParam(sourceFileIds) },
  ])
  return { declined: done.count }
}
