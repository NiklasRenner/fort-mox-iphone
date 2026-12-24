/**
 * Asks the phone's code and the running desktop app the same things and reports every difference.
 *   node dev/compare.ts <bridge> <catalog.db> <mine.db> <sql folder> [desktop address]
 * The two number copies, order lines and decks differently, so those numbers are left out.
 */
import { isDeepStrictEqual } from 'node:util'
import { startBridge } from './bridge.ts'
import * as catalog from '../src/phone/catalog.ts'
import * as collection from '../src/phone/collection.ts'
import * as decks from '../src/phone/decks.ts'
import * as orders from '../src/phone/orders.ts'
import * as prices from '../src/phone/prices.ts'
import { connectDatabase } from '../src/phone/db.ts'
import type { SearchSort } from '../src/api/types.ts'

const [program, catalogFile, mineFile, sqlFolder, desktop = 'http://127.0.0.1:8080'] = process.argv.slice(2)
const bridge = startBridge(program, [catalogFile, mineFile, sqlFolder])
connectDatabase(bridge)

/** Not on the phone, or numbered differently there. */
const LEFT_OUT = ['sellerUsername', 'sellerCountry', 'sourceFile', 'sourceOrderLine', 'itemIds', 'sha256']
const NUMBERED = ['idProduct', 'quantity']

function plain(v: unknown, key = ''): unknown {
  if (Array.isArray(v)) return v.map((x) => plain(x))
  if (v && typeof v === 'object') {
    return Object.fromEntries(Object.entries(v).sort(([a], [b]) => (a < b ? -1 : 1))
      .filter(([k, x]) => !LEFT_OUT.includes(k) && !(k === 'id' && typeof x === 'number') && x !== null && x !== undefined)
      .map(([k, x]) => [k, plain(x, k)]))
  }
  return typeof v === 'number' && !NUMBERED.includes(key) ? Math.round(v * 1e6) / 1e6 : v
}

function firstDifference(a: unknown, b: unknown, path = ''): string | undefined {
  if (isDeepStrictEqual(a, b)) return undefined
  if (a && b && typeof a === 'object' && typeof b === 'object') {
    for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
      const found = firstDifference((a as Record<string, unknown>)[k], (b as Record<string, unknown>)[k], `${path}.${k}`)
      if (found) return found
    }
  }
  return `${path}: phone ${JSON.stringify(a)?.slice(0, 160)} · desktop ${JSON.stringify(b)?.slice(0, 160)}`
}

const times: { what: string; ms: number }[] = []
let same = 0
const different: string[] = []

async function compare(what: string, path: string, phone: () => Promise<unknown>, tidy: (v: never) => unknown = (v) => v) {
  const res = await fetch(`${desktop}/api${path}`)
  const text = await res.text()
  const theirs: unknown = res.headers.get('content-type')?.includes('json') ? JSON.parse(text) : text
  const start = performance.now()
  let ours: unknown
  try { ours = await phone() } catch (e) { ours = { message: (e as Error).message } }
  times.push({ what, ms: performance.now() - start })
  const found = firstDifference(plain(tidy(ours as never)), plain(tidy(theirs as never)))
  if (found) different.push(`${what}  ${found}`)
  else same++
}

const QUERIES = ['', 'bolt', '"lightning bolt"', 'sol ring', 't:goblin', 'o:"draw a card" c:u', 's:mh3 r:m', 's:horizons', 's=kaladesh', 's:war', 'mv<=2 c:rg', 'mv:2-4 t:elf',
  'p:1-10 t:dragon', 'p:-1 s:ltr', 'p>=100', 'y:1994', 'y:2010-2015 r:mythic', 'is:owned', '!is:owned t:sliver', 'is:ownedcard t:instant', 'own:2', 'own>=3',
  'otag:removal c:b', 'f:modern t:planeswalker', 'banned:legacy', 'restricted:vintage', 'f:duel is:gc', 'restricted:duel', 'is:gamechanger', 'c:c t:artifact mv:0',
  'c:m t:legendary', 'c=rg', 'c<=rg t:shaman', 'i:wub t:vampire', 'i=wub', '!t:creature elf', 't:goblin or t:elf', 'c:r (t:goblin | t:dragon) mv<=3', '!(t:goblin or t:elf) s:lrw',
  'bolt or', '(t:elf', 'elf)', 'o:y', 'o:n s:mh3', 'foo:bar', 'p:5', 'c:xyz', 's:', 'mv:abc', 'x!y', 'r:q', "jace, the", 'æther', 'lim-dûl', 'emblem', 'fire // ice', 'Captain America']
const SORTS: SearchSort[] = ['NAME', 'PRICE_DESC', 'PRICE_ASC', 'NEWEST', 'SET']

const mine = await collection.entries()
const everyDeck = await decks.decks()
for (const d of everyDeck) QUERIES.push(`deck:"${d.deck.name}"`, `deck:"${d.deck.name}" is:owned`)

for (const [i, q] of QUERIES.entries()) {
  for (const unique of [true, false]) {
    const sort = SORTS[(i + Number(unique)) % SORTS.length]
    for (const s of new Set<SearchSort>(['NAME', sort])) {
      const params = { q, unique, sort: s, limit: 60, offset: s === 'NAME' ? 0 : 60 }
      await compare(`search ${JSON.stringify(params)}`, `/cards/search?${new URLSearchParams(Object.entries(params).map(([k, v]) => [k, String(v)]))}`,
        () => catalog.search(params))
    }
  }
  const sorted = (m: { ids?: number[]; preferred?: number[] }) => ({ ...m, ids: m.ids?.sort(), preferred: m.preferred?.sort() })
  await compare(`owned ${q}`, `/cards/owned-matches?q=${encodeURIComponent(q)}`, () => catalog.ownedMatches(q), sorted)
}

// equal values are in no particular order
const byCard = (l: { card: { idProduct: number }; foil: boolean }[]) => l.map((e) => ({ ...e, key: `${e.card.idProduct}${e.foil}` })).sort((a, b) => (a.key < b.key ? -1 : 1))
await compare('collection', '/collection', collection.entries, byCard)
await compare('collection summary', '/collection/summary', collection.summary)
await compare('value history', '/collection/value-history', collection.valueHistory)
await compare('pending', '/collection/pending', () => collection.pending())
await compare('tags', '/cards/tags', catalog.cardTags)
await compare('orders', '/orders', orders.orders, (l: { orderId: string }[]) => l.sort((a, b) => (a.orderId < b.orderId ? -1 : 1)))
const everyOrder = await orders.orders()
for (const o of everyOrder.filter((_, i) => i % 12 === 0)) await compare(`order ${o.orderId}`, `/orders/${o.orderId}`, () => orders.order(o.orderId))
await compare('card data', '/card-data', catalog.cardData, (v: { expansions: { idExpansion: number }[] }) =>
  ({ ...v, expansions: v.expansions.sort((a, b) => a.idExpansion - b.idExpansion) }))
await compare('uncertain cards', '/card-data/products', () => catalog.cardDataProducts())

const cards = [...mine.filter((_, i) => i % 25 === 0).map((e) => e.card.idProduct), 1, 2, 5000, 300000, 825726, 892976]
for (const id of cards) {
  await compare(`card ${id}`, `/cards/${id}`, () => catalog.card(id))
  await compare(`history ${id}`, `/cards/${id}/history`, () => prices.history(id))
  await compare(`history 30 ${id}`, `/cards/${id}/history?days=30`, () => prices.history(id, 30))
  await compare(`candidates ${id}`, `/cards/${id}/candidates`, () => catalog.linkCandidates(id))
}

const theirDecks = await (await fetch(`${desktop}/api/decks`)).json() as { deck: { id: number; name: string } }[]
await compare('decks', '/decks', decks.decks)
for (const d of everyDeck) {
  const id = theirDecks.find((t) => t.deck.name === d.deck.name)!.deck.id
  await compare(`deck export ${d.deck.name}`, `/decks/${id}/export`, () => decks.exportDeck(d.deck.id))
}
const oracle = everyDeck[0].cards[0].oracleId!
await compare('deck printings', `/decks/printings/${oracle}`, () => decks.deckPrintings(oracle),
  (l: { gameChanger: unknown }[]) => l.map((p) => ({ ...p, gameChanger: !!p.gameChanger })))

console.log(`${same} the same, ${different.length} different`)
for (const d of different.slice(0, 40)) console.log(' -', d)
times.sort((a, b) => b.ms - a.ms)
console.log(`slowest: ${times.slice(0, 12).map((t) => `${t.what} ${Math.round(t.ms)} ms`).join('\n         ')}`)
console.log(`middle ${times[times.length >> 1].ms.toFixed(1)} ms of ${times.length}`)
bridge.stop()
