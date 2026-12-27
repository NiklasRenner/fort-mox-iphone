/** What you bought on Cardmarket. The seller is left out: the phone doesn't keep other people's names. */
import type { Imported, OrderDetail, OrderLine, OrderStatus, OrderSummary, SourceFile } from '../api/types'
import { plural } from '../lib/format'
import { keySteps, linkSteps } from './bought'
import { Refused, change, now, query, type Step } from './db'
import { isOrderCsv, parseOrders, type Order } from './orderCsv'

const ORDER = `
  SELECT o.order_id, o.purchased_at, o.article_count, o.merchandise_cents, o.shipping_cents, o.fee_cents, o.total_cents, f.file_name AS source_file,
         o.status, o.status_note, o.status_at,
         (SELECT COUNT(*) FROM collection_item ci JOIN order_line l ON l.id = ci.source_order_line WHERE l.order_id = o.order_id) AS collection_cards
  FROM purchase_order o JOIN source_file f ON f.id = o.source_file_id`

export const orders = () => query<OrderSummary>(`${ORDER} ORDER BY o.purchased_at DESC, o.order_id DESC`)

const lines = async (where: string, params: Record<string, string | number>): Promise<OrderLine[]> =>
  (await query<OrderLine>(`
    SELECT l.id, l.order_id, l.line_no, l.id_product, l.quantity, l.name, l.expansion, l.collector_number, l.rarity, l.condition, l.language, l.foil,
           l.unit_price_cents, l.kind, l.collection_status, o.purchased_at, o.status AS order_status,
           (SELECT COUNT(*) FROM collection_item ci WHERE ci.source_order_line = l.id) AS in_collection
    FROM order_line l JOIN purchase_order o ON o.order_id = l.order_id ${where}`, params)).map((l) => ({ ...l, foil: !!l.foil }))

export const linesForProduct = (id: number) => lines('WHERE l.id_product = :id ORDER BY o.purchased_at', { id })

export async function order(orderId: string): Promise<OrderDetail> {
  const [found] = await query<OrderSummary>(`${ORDER} WHERE o.order_id = :id`, { id: orderId })
  if (!found) throw new Refused('No such order')
  return { order: found, lines: await lines('WHERE l.order_id = :id ORDER BY l.line_no', { id: orderId }) }
}

/** Refunded or never received: its cards leave the collection, until the status is taken off again. */
export async function setOrderStatus(orderId: string, status: OrderStatus | null, note?: string): Promise<OrderDetail> {
  await change([{
    sql: 'UPDATE purchase_order SET status = :status, status_note = :note, status_at = :at WHERE order_id = :id',
    params: { id: orderId, status, note: status ? note?.trim() || null : null, at: status ? now() : null },
  }])
  return order(orderId)
}

// ----- import -----

export const files = () => query<SourceFile>('SELECT id, file_name, kind, size_bytes, imported_at, summary FROM source_file ORDER BY id DESC')

/** How long a text is as a UTF-8 file. */
const bytes = (text: string) => encodeURIComponent(text).replace(/%../g, '.').length

/** Adds the orders the phone doesn't have yet, by Cardmarket's order number, so overlapping files never count twice. */
export async function importOrders(fileName: string, text: string): Promise<Imported> {
  if (!isOrderCsv(text)) throw new Refused("This isn't a Cardmarket order export")
  const all = parseOrders(text)
  const known = new Set((await query<{ orderId: string }>('SELECT order_id FROM purchase_order WHERE order_id IN (SELECT value FROM json_each(:ids))',
    { ids: all.map((o) => o.orderId) })).map((o) => o.orderId))
  const fresh = [...new Map(all.filter((o) => !known.has(o.orderId)).map((o) => [o.orderId, o])).values()]
  const duplicates = all.length - fresh.length
  const articles = fresh.reduce((n, o) => n + o.lines.length, 0)
  const message = `${plural(fresh.length, 'new order')} (${plural(articles, 'article')})${duplicates ? `, ${duplicates} already imported` : ''}`
  if (!fresh.length) return { fileId: null, added: 0, duplicates, message }
  const [file] = await change([
    {
      sql: 'INSERT INTO source_file (fingerprint, file_name, kind, size_bytes, imported_at, summary) VALUES (:print, :name, :kind, :size, :now, :summary)',
      params: { print: `orders:${fresh.map((o) => o.orderId).join()}`, name: fileName, kind: 'ORDER_CSV', size: bytes(text), now: now(), summary: message },
    },
    ...fresh.flatMap(orderSteps),
    ...keySteps, ...linkSteps.map((s) => ({ ...s, params: { now: now() } })),
  ])
  return { fileId: file.row, added: fresh.length, duplicates, message }
}

function orderSteps(o: Order): Step[] {
  const { lines, ...facts } = o
  return [
    {
      sql: `INSERT INTO purchase_order (order_id, source_file_id, purchased_at, article_count, merchandise_cents, shipping_cents, fee_cents, total_cents, currency)
            VALUES (:orderId, :file, :purchasedAt, :articleCount, :merchandiseCents, :shippingCents, :feeCents, :totalCents, :currency)`,
      params: { ...facts, file: { step: 0 } },
    },
    ...lines.map((l) => ({
      sql: `INSERT INTO order_line (order_id, line_no, id_product, quantity, name, expansion, collector_number, rarity, condition, language, foil, signed,
              altered, unit_price_cents, kind, raw_description)
            VALUES (:orderId, :lineNo, :idProduct, :quantity, :name, :expansion, :collectorNumber, :rarity, :condition, :language, :foil, :signed,
              :altered, :unitPriceCents, :kind, :rawDescription)`,
      params: { ...l, orderId: o.orderId },
    })),
  ]
}
