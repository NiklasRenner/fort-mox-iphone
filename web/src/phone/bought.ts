/** Which bought card each copy is (copy_order and bought_copy in mine.sql). With it, an order that is read again, or on another phone, finds its cards. */
import { change, first, type Step } from './db'

const NEW_KEYS = `
  SELECT c.no, b.key, (SELECT status FROM purchase_order WHERE order_id = b.order_id)
  FROM (SELECT no, source_order_line AS line, ROW_NUMBER() OVER (PARTITION BY source_order_line ORDER BY no) AS nr
        FROM copy WHERE source_order_line IS NOT NULL AND no NOT IN (SELECT copy_no FROM copy_order)) c
  JOIN (SELECT order_line AS line, order_id, key, ROW_NUMBER() OVER (PARTITION BY order_line ORDER BY nr) AS nr
        FROM bought_copy WHERE key NOT IN (SELECT key FROM copy_order)) b ON b.line = c.line AND b.nr = c.nr`

/** Copies that came from an order get the key of one of its cards. */
export const keySteps: Step[] = [{ sql: `INSERT INTO copy_order (copy_no, key, status) ${NEW_KEYS}` }]

/** For copies from before there were keys, and from an older backup file. */
export async function giveKeys(): Promise<void> {
  if (await first(`${NEW_KEYS} LIMIT 1`)) await change(keySteps)
}

/** Orders find the cards that were there before them. An order that has all its cards doesn't ask any more, and knows when it was refunded. */
export const linkSteps: Step[] = [
  {
    sql: `UPDATE copy SET source_order_line = b.order_line FROM copy_order k JOIN bought_copy b ON b.key = k.key
          WHERE k.copy_no = copy.no AND copy.source_order_line IS NULL`,
  },
  {
    sql: `UPDATE order_line SET collection_status = 'ADDED' WHERE collection_status IS NULL AND id IN (
            SELECT order_line FROM bought_copy b LEFT JOIN copy_order k ON k.key = b.key GROUP BY order_line HAVING COUNT(*) = COUNT(k.key))`,
  },
  {
    sql: `UPDATE purchase_order SET status = s.status, status_at = :now
          FROM (SELECT l.order_id, MAX(k.status) AS status FROM copy_order k JOIN copy c ON c.no = k.copy_no JOIN order_line l ON l.id = c.source_order_line GROUP BY l.order_id) s
          WHERE s.order_id = purchase_order.order_id AND s.status IS NOT purchase_order.status`,
  },
]
