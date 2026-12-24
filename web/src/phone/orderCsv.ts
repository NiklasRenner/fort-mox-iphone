/** Reads Cardmarket's "Purchased Orders" and "Purchased Shipments" exports. No database here. */

export interface OrderLine {
  lineNo: number; idProduct: number; quantity: number; name: string; expansion: string | null; collectorNumber: string | null
  rarity: string | null; condition: string | null; language: string | null; foil: boolean; signed: boolean; altered: boolean
  unitPriceCents: number; kind: 'SINGLE' | 'OTHER'; rawDescription: string
}
export interface Order {
  orderId: string; purchasedAt: string; articleCount: number; merchandiseCents: number; shippingCents: number; feeCents: number; totalCents: number
  currency: string; lines: OrderLine[]
}

/** "12,47", "0,05", "1.234,50" or "0,49 EUR" as cents. */
export function parseCents(text: string | undefined): number {
  let s = (text ?? '').replace('EUR', '').trim()
  if (!s) return 0
  if (s.includes(',')) s = s.replaceAll('.', '').replace(',', '.')
  const cents = Math.round(Number(s) * 100)
  if (Number.isNaN(cents)) throw new Error(`"${text}" isn't an amount`)
  return cents
}

/** Rows of a semicolon-separated file; a field in quotes may hold semicolons, line breaks and doubled quotes. */
export function parseCsv(text: string): string[][] {
  const rows: string[][] = []
  let row: string[] = [], field = '', quoted = false
  const endRow = () => { row.push(field.trim()); field = ''; if (row.some(Boolean)) rows.push(row); row = [] }
  const s = text.replace(/^\uFEFF/, '')
  for (let i = 0; i < s.length; i++) {
    const c = s[i]
    if (quoted) {
      if (c !== '"') field += c
      else if (s[i + 1] === '"') { field += c; i++ } else quoted = false
    } else if (c === '"' && !field.trim()) { quoted = true; field = '' }
    else if (c === ';') { row.push(field.trim()); field = '' }
    else if (c === '\n') endRow()
    else if (c !== '\r') field += c
  }
  endRow()
  return rows
}

export const isOrderCsv = (text: string) => /^\uFEFF?"?OrderID"?;/.test(text)

export function parseOrders(text: string): Order[] {
  const [header, ...rows] = parseCsv(text)
  return rows.map((row) => {
    const get = (column: string) => {
      const at = header.indexOf(column)
      if (at < 0) throw new Error(`The file has no column "${column}"`)
      return row[at] ?? ''
    }
    const orderId = get('OrderID')
    const descriptions = get('Description').split(' | ')
    const products = get('Product ID').split('|')
    const names = header.includes('Localized Product Name') ? get('Localized Product Name').split(' | ') : []
    if (descriptions.length !== products.length) {
      throw new Error(`Order ${orderId}: ${descriptions.length} articles but ${products.length} product ids`)
    }
    return {
      orderId,
      purchasedAt: get('Date of Purchase').replace(' ', 'T').replace(/:00$/, ''),
      articleCount: Number(get('Article Count')),
      merchandiseCents: parseCents(get('Merchandise Value')),
      shippingCents: parseCents(get('Shipment Costs')),
      feeCents: parseCents(get('Trustee service fee')),
      totalCents: parseCents(get('Total Value')),
      currency: get('Currency'),
      lines: descriptions.map((d, i) => parseArticle(i + 1, Number(products[i]), d, names.length === descriptions.length ? names[i] : undefined)),
    }
  })
}

const CONDITIONS = ['MT', 'NM', 'EX', 'GD', 'LP', 'PL', 'PO']

/**
 * One article of the Description column:
 *   1x Banon, the Returners' Leader (Commander: FINAL FANTASY) - 78 - Rare - NM - English - 0,49 EUR
 *   1x Narwhal (Homelands) - Rare - NM - English - 0,95 EUR                     (no collector number)
 *   1x Swamp (V.1) (Universes Beyond: Fallout) - 321 - Land - NM - English - Foil - 0,45 EUR
 *   2x 100 KMC Perfect Sized Sleeves (Version 2) - English - 2,89 EUR          (not a card)
 * The condition splits it: before it name, number and rarity; after it language, extras and price.
 */
export function parseArticle(lineNo: number, idProduct: number, description: string, localizedName?: string): OrderLine {
  const raw = description.trim()
  const parts = raw.split(' - ').map((p) => p.trim())
  const last = parts.length - 1
  if (last < 1) throw new Error(`Can't read the article "${raw}"`)
  const at = parts.findLastIndex((p, i) => i > 0 && i < last && CONDITIONS.includes(p))
  const single = at > 0
  const numbered = single && at - 1 >= 2
  const head = parts.slice(0, single ? (numbered ? at - 2 : at - 1) : Math.max(1, last - 1)).join(' - ')
  const m = /^(\d+)x\s+(.*?)\s*\(([^()]*)\)\s*$/.exec(head) ?? /^(\d+)x\s+(.*)$/.exec(head)
  if (!m) throw new Error(`Can't read the article "${raw}"`)
  const extras = single ? parts.slice(at + 2, last) : []
  return {
    lineNo, idProduct,
    quantity: Number(m[1]),
    name: localizedName?.trim() || m[2].trim(),
    expansion: m[3]?.trim() ?? null,
    collectorNumber: numbered ? parts[at - 2] : null,
    rarity: single ? parts[at - 1] : null,
    condition: single ? parts[at] : null,
    language: single ? (at + 1 < last ? parts[at + 1] : null) : last >= 2 ? parts[last - 1] : null,
    foil: extras.includes('Foil'), signed: extras.includes('Signed'), altered: extras.includes('Altered'),
    unitPriceCents: parseCents(parts[last]),
    kind: single ? 'SINGLE' : 'OTHER',
    rawDescription: raw,
  }
}
