import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { change } from '../src/phone/db.ts'
import { startBridge } from './bridge.ts'

const root = join(import.meta.dirname, '../..')
/** The app's database code, built with `make -C tools`; tests that need it are left out when it isn't there. */
export const program = process.env.FORT_MOX_BRIDGE ?? join(root, 'build/tools/bridge')
const sql = join(root, 'Core/catalog/sql')

type Row = Record<string, string | number | null>
export interface Printing { id: string; oracle: string; name: string; set: string; number: string; finishes?: string; type?: string; text?: string; layout?: string; back?: string; faces?: Row[] }

/** A phone with a handful of cards, for tests: real files, answered by the app's own database code. */
export function makePhone(printings: Printing[], listings: { id: number; printing: string; finish?: string }[]) {
  const folder = mkdtempSync(join(tmpdir(), 'fort-mox-'))
  const [catalog, mine] = ['catalog.db', 'mine.db'].map((f) => join(folder, f))
  const db = new DatabaseSync(catalog)
  db.exec(readFileSync(join(sql, 'catalog.sql'), 'utf8'))
  const add = (table: string, row: Row) =>
    db.prepare(`INSERT INTO ${table} (${Object.keys(row).join()}) VALUES (${Object.keys(row).map(() => '?').join()})`).run(...Object.values(row))
  for (const p of printings) {
    add('scryfall_card', {
      id: p.id, cardmarket_id: listings.find((l) => l.printing === p.id)?.id ?? null, oracle_id: p.oracle, name: p.name, set_code: p.set, set_name: p.set.toUpperCase(), collector_number: p.number, released_at: '2024-01-01',
      type_line: p.type ?? 'Artifact', oracle_text: p.text ?? '', finishes: p.finishes ?? 'nonfoil,foil', kind: 'CARD', image_normal: 'https://x',
      layout: p.layout ?? 'normal', image_back: p.back ?? null,
    })
    p.faces?.forEach((face, place) => add('card_face', { card_id: p.id, place, ...face }))
  }
  for (const l of listings) {
    const p = printings.find((x) => x.id === l.printing)!
    add('cm_product', { id_product: l.id, name: p.name })
    add('product', {
      id_product: l.id, name: p.name, set_name: p.set.toUpperCase(), set_code: p.set, collector_number: p.number, oracle_id: p.oracle, scryfall_id: p.id,
      printing_id: p.id, finish: l.finish ?? null, match_type: 'EXACT', link_method: 'CARDMARKET_ID', is_mtg: 1, link_certain: 1,
    })
    add('current_price', { id_product: l.id, value: 100, value_foil: 300, value_prev: 80, value_foil_prev: 200 })
  }
  db.exec(readFileSync(join(sql, 'search_index.sql'), 'utf8'))
  db.exec('UPDATE card_search SET price = 100, price_rank = card_rank')
  add('app_state', { key: 'prices.latest', value: '2026-12-22' })
  add('app_state', { key: 'prices.previous', value: '2026-11-22' })
  db.close()
  const own = new DatabaseSync(mine)
  own.exec(readFileSync(join(sql, 'mine.sql'), 'utf8'))
  own.close()
  return {
    /** with a key, it can also reach a repository */
    start: (key?: string) => startBridge(program, [catalog, mine, sql, ...(key ? [join(folder, 'cloud.git'), key] : [])]),
    /** rows of your own file, read past the app */
    rows: (query: string): Row[] => {
      const file = new DatabaseSync(mine)
      try { return file.prepare(query).all() as Row[] } finally { file.close() }
    },
    write: (statement: string) => {
      const file = new DatabaseSync(mine)
      try { file.exec(statement) } finally { file.close() }
    },
    file: (name: string) => join(folder, name),
    remove: () => rmSync(folder, { recursive: true }),
  }
}

/** Copies you own, as an order or an old backup leaves them: in no collection yet. */
export const own = (idProduct: number, quantity = 1, foil = false) => change(Array.from({ length: quantity }, () => ({
  sql: "INSERT INTO copy (id_product, foil, condition, acquired_on, added_at) VALUES (:idProduct, :foil, 'EX', '2026-12-20', '2026-12-20')", params: { idProduct, foil },
})))
