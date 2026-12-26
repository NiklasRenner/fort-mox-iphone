import { existsSync } from 'node:fs'
import { join } from 'node:path'
import { createContext, runInContext } from 'node:vm'
import { build } from 'vite'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import type { Bridge } from '../src/phone/db.ts'
import { makePhone, program } from '../dev/phone.ts'
import { misfit, readRules, toSwift } from './swift.ts'

/** The Cards page with nothing filled in. */
const anyCard = {
  mine: true, q: '', reversed: false, colors: '', types: [], rarities: [], finish: 'all', gain: 'all', bought: 'ANY', everyPrinting: false, table: false, limit: 60,
}
const model = readRules(join(import.meta.dirname, '../src/native/rules.ts'))

/** The rules as the app has them: their script alone in an engine without a web page. */
async function startRules(bridge: Bridge) {
  const built = await build({ configFile: join(import.meta.dirname, 'vite.config.ts'), logLevel: 'silent', build: { write: false } }) as unknown as { output: { code: string }[] }[]
  const pass = (ask: (r: string) => Promise<string>) => (r: string, done: (s: string) => void, failed: (s: string) => void) => { ask(r).then(done, (e: Error) => failed(e.message)) }
  const engine = createContext({ phone: { query: pass(bridge.query), change: pass(bridge.change), random: () => Math.floor(Math.random() * 2 ** 32) } })
  runInContext(`delete globalThis.console; ${built[0].output[0].code}`, engine)
  return (what: string, ...values: unknown[]) => new Promise<unknown>((done, failed) => {
    engine.ask(what, JSON.stringify(values.map((v) => v ?? null)), (text: string) => done(JSON.parse(text)), (why: string) => failed(new Error(why)))
  })
}

describe('The Swift side', () => {
  const swift = toSwift(model)
  it('has whole numbers, fractions, choices and what may be missing', () => {
    expect(swift).toContain('    var changePct: Double\n')
    expect(swift).toContain('    var trend: Int?\n')
    expect(swift).toContain('    case priceDesc = "PRICE_DESC"\n')
    expect(swift).toContain('func movers(_ asked: MoversAsked) async throws -> MoversView { try await ask("movers", asked) }')
  })
  it('lets you leave out only what the rule lets you leave out', () => {
    expect(swift).toContain('func pinLink(_ idProduct: Int, scryfallId: String?, note: String? = nil)')
    expect(swift).toContain('func deleteScanSession(_ id: Int?)')
  })
})

describe.skipIf(!existsSync(program))('The rules without a web page', () => {
  const p = makePhone([
    { id: 'ring', oracle: 'o-ring', name: 'Sol Ring', set: 'cmm', number: '410' },
    { id: 'gix', oracle: 'o-gix', name: 'Gix, Yawgmoth Praetor', set: 'bro', number: '95', type: 'Legendary Creature — Phyrexian Praetor' },
  ], [{ id: 1, printing: 'ring' }, { id: 3, printing: 'gix' }])
  const bridge = p.start()
  let run: Awaited<ReturnType<typeof startRules>>
  const asked = new Set<string>()
  /** Asks a rule, and refuses an answer that Swift couldn't read. */
  const ask = async (what: string, ...values: unknown[]) => {
    asked.add(what)
    const answer = await run(what, ...values)
    expect(misfit(model, model.rules.find((r) => r.name === what)!.answer, answer), what).toBeUndefined()
    return answer as never
  }
  beforeAll(async () => { run = await startRules(bridge) })
  afterAll(() => {
    bridge.stop()
    p.remove()
  })

  it('answers everything in the types it promised', async () => {
    const { id } = await ask('addItem', { idProduct: 1, quantity: 2, foil: false, unitPriceCents: 80 }) as { id: number }
    await ask('updateItem', id, { quantity: 3, condition: 'NM' })
    expect(await ask('collection')).toMatchObject([{ quantity: 3, valueCents: 300, card: { name: 'Sol Ring' } }])
    for (const what of ['home', 'searchSyntax', 'status', 'collectionSummary', 'valueHistory', 'cardTags', 'cardData', 'cardDataProducts', 'orders', 'orderFiles', 'pending']) await ask(what)
    await ask('search', { q: 'ring', sort: 'PRICE_DESC' })
    await ask('ownedMatches', 'ring')
    await ask('linkCandidates', 1)
    await ask('pinLink', 1, 'ring', 'mine')
    expect(p.rows('SELECT scryfall_id FROM link_override')).toEqual([{ scryfall_id: 'ring' }])
    await ask('pinLink', 1, null)
    expect(p.rows('SELECT * FROM link_override')).toEqual([])
    await ask('history', 1)
    expect(await ask('cards', anyCard)).toMatchObject({ count: 1, sort: 'value', cards: [{ name: 'Sol Ring', copies: 3, value: 100, total: 300, paid: 240, gain: 60 }] })
    expect(await ask('cards', { ...anyCard, mine: false, reversed: true, sort: 'value', types: ['Creature', 'Artifact'] })).toMatchObject({ count: 2 })
    expect(await ask('cards', { ...anyCard, types: ['Creature'] })).toMatchObject({ count: 0 })
    expect(await ask('cardView', 1)).toMatchObject({
      facts: ['#410'], prices: [{ foil: false, paid: 80 }, { foil: true, paid: null }], inCollections: [{ quantity: 3, gain: 60, value: 300, place: 'My collection', line: 'Normal · NM' }], onLists: [], inDecks: [],
      printings: [{ current: true, tile: { copies: 3 } }],
    })
    expect(await ask('tiles', [{ idProduct: 3, foil: true }, { idProduct: 987654, foil: false }])).toMatchObject([{ name: 'Gix, Yawgmoth Praetor', foil: true }])
    expect(await ask('setOf', 3)).toMatchObject([{ name: 'Gix, Yawgmoth Praetor' }])
    await ask('movers', { limit: 5 })

    const text = 'OrderID;Username;Name;Street;City;Country;Is Professional;VAT Number;Date of Purchase;Article Count;Merchandise Value;Shipment Costs;Trustee service fee;Total Value;Currency;Description;Product ID;Localized Product Name\n'
      + "9002;seller;Name;Street;City;Denmark;;;2026-01-10 12:00:00;1;4,00;1,50;0,10;5,60;EUR;1x Gix, Yawgmoth Praetor (The Brothers' War) - 95 - Mythic - EX - English - Foil - 5,00 EUR;3;"
    await ask('importOrders', 'orders.csv', text)
    expect(await ask('pending')).toMatchObject({ cards: 1 })
    await ask('acceptPending')
    await ask('declinePending', [1])
    await ask('order', '9002')
    expect(await ask('setOrderStatus', '9002', 'REFUNDED', 'sent back')).toMatchObject({ order: { status: 'REFUNDED' } })
    expect(await ask('setOrderStatus', '9002', null)).toMatchObject({ order: { status: null } })
    expect(await ask('card', 3)).toMatchObject({ owned: [{ foil: true }], purchases: [{ orderId: '9002' }] })

    const made = await ask('createDeck', 'Gix') as { id: number }
    const card = await ask('addDeckCard', made.id, { scryfallId: 'ring' }) as { id: number }
    await ask('changeDeckCard', made.id, card.id, { quantity: 2 })
    await ask('updateDeck', made.id, 'Gix again', 'commander', null)
    expect(await ask('importIntoDeck', made.id, '1 Gix, Yawgmoth Praetor (BRO) 95', false)).toMatchObject({ cards: 1 })
    await ask('importDeck', 'Other', null, '1 Sol Ring (CMM) 410\n1 No Such Card')
    expect(await ask('deck', made.id)).toMatchObject({ deck: { name: 'Gix again' } })
    expect(await ask('deckPage', made.id, 'type', 'name')).toMatchObject({
      size: 100, sections: [{ name: 'Creatures', count: 1 }, { name: 'Artifacts', count: 2, valueCents: 200 }], cards: 3, ownAnyPrinting: 3, missing: [],
    })
    expect(await ask('deckTiles')).toContainEqual(expect.objectContaining({ name: 'Gix again', cards: '3/100 cards', about: 'Commander' }))
    expect(await ask('decks')).toHaveLength(2)
    expect(await ask('exportDeck', made.id)).toContain('Sol Ring')
    await ask('deckPrintings', 'o-ring')
    await ask('deleteDeck', made.id)

    const { id: binder } = await ask('makePlace', 'collection', 'Binder') as { id: number }
    const { id: wants } = await ask('makePlace', 'list', 'Wants') as { id: number }
    await ask('renamePlace', 'list', wants, 'Wishlist')
    await ask('coverPlace', 'collection', binder, 1)
    const some = { idProduct: 3, finish: 'foil', quantity: 2, anyPrinting: false }
    const added = await ask('addCards', 'collection', binder, [some], []) as { undo: string }
    await ask('addCards', 'list', wants, [{ ...some, anyPrinting: true }])
    expect(await ask('places')).toMatchObject([{ name: 'My collection' }, { name: 'Binder', cards: 2 }, { name: 'Wishlist', cards: 2 }, { kind: 'deck' }])
    expect(await ask('placeView', 'collection', binder)).toMatchObject({ cards: 2, valueCents: 600 })
    expect(await ask('home')).toMatchObject({ collections: [{}, { name: 'Binder', changeCents: 200, tiles: [{ copies: 2 }] }], lists: [{ name: 'Wishlist', tiles: [{ from: true }] }] })
    expect(await ask('cardView', 3)).toMatchObject({ inCollections: [{ place: 'My collection' }, { place: 'Binder' }], onLists: [{ line: 'Any printing · Foil' }] })
    const { cards: [there] } = await ask('cards', { ...anyCard, collection: binder }) as { cards: { nos: number[] }[] }
    await ask('undo', (await ask('moveCards', there.nos, 1) as { undo: string }).undo)
    await ask('removeCards', 'collection', there.nos)
    await ask('undo', added.undo)
    expect(await ask('addView', 1)).toMatchObject({ name: 'Sol Ring', cheapest: 100, printings: [{ label: 'CMM #410', finishes: [{ finish: 'nonfoil', value: 100 }, { finish: 'foil', value: 300 }] }] })
    const other = await ask('createDeck', 'Parts') as { id: number }, part = await ask('addDeckCard', other.id, { idProduct: 1 }) as { id: number }
    expect(await ask('deckFinds', other.id, { ...anyCard, mine: false, q: 'ring' })).toMatchObject({ count: 1, cards: [{ inDeck: 1, tile: { name: 'Sol Ring' } }] })
    expect(await ask('deckPage', other.id, 'type', 'name', 't:creature')).toMatchObject({ sections: [], cards: 1 })
    await ask('moveInDeck', other.id, [part.id], 'maybe')
    await ask('deletePlace', 'collection', binder, 1)

    await ask('startScanSession')
    p.write(`INSERT INTO scan (uuid, taken_at, session_id, state) SELECT 'photo-' || value, '2026-01-01T10:00:00Z', (SELECT MAX(id) FROM scan_session), IIF(value = 3, 'new', 'pending') FROM json_each('[1, 2, 3]')`)
    const [a, b] = await ask('scansToAdd') as { photo: { id: number } }[]
    await ask('chooseCard', a.photo.id, 'ring', 'nonfoil', true)
    await ask('skipScan', b.photo.id)
    await ask('scanSessions')
    expect(await ask('scanned')).toMatchObject({ ready: 1, valueCents: 100, cards: [{ reading: true, uuid: 'photo-3' }, { name: 'Sol Ring', printing: 'CMM 410', finish: 'nonfoil' }] })
    expect(await ask('scanPlan', [a.photo.id], false, false)).toEqual({ add: [], skip: [a.photo.id], remove: [] })  // you have it already
    expect(await ask('scanPlan', [a.photo.id], false, true)).toEqual({ add: [a.photo.id], skip: [], remove: [] })
    expect(await ask('acceptScans', [a.photo.id], [], { newName: 'Scanned' })).toMatchObject({ added: 1, deckCards: 1 })
    await ask('deleteScanSession', null)
    await ask('deleteItem', id)
    expect(model.rules.map((r) => r.name).filter((name) => !asked.has(name))).toEqual([])
  })

  it('says why it refuses something', async () => {
    await expect(run('card', 12345)).rejects.toThrow(/./)
    await expect(run('changeDeckCard', 99, 1, {})).rejects.toThrow('No such card in this deck')
  })
})
