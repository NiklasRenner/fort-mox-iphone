import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { createContext, runInContext } from 'node:vm'
import { build } from 'vite'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import type { Bridge } from '../src/phone/db.ts'
import { makePhone, program } from '../dev/phone.ts'
import { misfit, readRules, toSwift } from './swift.ts'

/** The Cards page with nothing filled in. */
const anyCard = {
  mine: true, q: '', reversed: false, colors: '', colorWay: 'has', types: [], rarities: [], sets: [], tags: [], finish: 'all', gain: 'all', bought: 'ANY', everyPrinting: false, table: false, limit: 60,
}
const model = readRules(join(import.meta.dirname, '../src/native/rules.ts'))

/** The rules as the app has them: their script alone in an engine without a web page. */
async function startRules(bridge: Bridge & { git: (r: string) => Promise<string> }, repository: string) {
  const built = await build({ configFile: join(import.meta.dirname, 'vite.config.ts'), logLevel: 'silent', build: { write: false } }) as unknown as { output: { code: string }[] }[]
  const pass = (ask: (r: string) => Promise<string>) => (r: string, done: (s: string) => void, failed: (s: string) => void) => { ask(r).then(done, (e: Error) => failed(e.message)) }
  const engine = createContext({ phone: { query: pass(bridge.query), change: pass(bridge.change), git: pass((r) => bridge.git(r.replace('git@github.com:you/cards.git', repository))), random: () => Math.floor(Math.random() * 2 ** 32) } })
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
    expect(swift).toContain('    case last30Days = "LAST_30_DAYS"\n')
    expect(swift).toContain('func movers(_ asked: MoversAsked) async throws -> MoversView { try await ask("movers", asked) }')
  })
  it('lets you leave out only what the rule lets you leave out', () => {
    expect(swift).toContain('func pinLink(_ idProduct: Int, scryfallId: String?, note: String? = nil)')
    expect(swift).toContain('func deletePlace(_ kind: PlaceKind, id: Int, cardsTo: Int? = nil)')
  })
})

describe.skipIf(!existsSync(program))('The rules without a web page', () => {
  const p = makePhone([
    { id: 'ring', oracle: 'o-ring', name: 'Sol Ring', set: 'cmm', number: '410' },
    { id: 'gix', oracle: 'o-gix', name: 'Gix, Yawgmoth Praetor', set: 'bro', number: '95', type: 'Legendary Creature — Phyrexian Praetor' },
  ], [{ id: 1, printing: 'ring' }, { id: 3, printing: 'gix' }])
  const key = p.file('key'), repository = p.file('cards.git')
  execFileSync(program, ['key', key])
  execFileSync('git', ['init', '-q', '--bare', repository])
  const bridge = p.start(key)
  let run: Awaited<ReturnType<typeof startRules>>
  const asked = new Set<string>()
  /** Asks a rule, and refuses an answer that Swift couldn't read. */
  const ask = async (what: string, ...values: unknown[]) => {
    asked.add(what)
    const answer = await run(what, ...values)
    expect(misfit(model, model.rules.find((r) => r.name === what)!.answer, answer), what).toBeUndefined()
    return answer as never
  }
  beforeAll(async () => { run = await startRules(bridge, repository) })
  afterAll(() => {
    bridge.stop()
    p.remove()
  })

  it('answers everything in the types it promised', async () => {
    await ask('addCards', 'collection', 1, [{ idProduct: 1, finish: 'nonfoil', quantity: 3, anyPrinting: false, condition: 'NM', unitPriceCents: 80 }])
    for (const what of ['home', 'searchSyntax', 'status', 'cardTags', 'cardSets']) await ask(what)
    await ask('search', { q: 'ring', sort: 'PRICE' })
    await ask('linkCandidates', 1)
    await ask('pinLink', 1, 'ring', 'mine')
    expect(p.rows('SELECT scryfall_id FROM link_override')).toEqual([{ scryfall_id: 'ring' }])
    await ask('pinLink', 1, null)
    expect(p.rows('SELECT * FROM link_override')).toEqual([])
    await ask('history', 1)
    expect(await ask('cards', anyCard)).toMatchObject({ count: 1, sort: 'value', cards: [{ name: 'Sol Ring', copies: 3, value: 100, total: 300, paid: 240, gain: 60 }] })
    expect(await ask('cards', { ...anyCard, mine: false, reversed: true, sort: 'value', types: ['Creature', 'Artifact'] })).toMatchObject({ count: 2 })
    // every order there is for all cards can be turned round
    const inOrder = async (sort: string, reversed: boolean) => (await ask('cards', { ...anyCard, mine: false, sort, reversed }) as { cards: { name: string }[] }).cards.map((c) => c.name)
    for (const sort of ['name', 'set']) expect(await inOrder(sort, true), sort).toEqual((await inOrder(sort, false)).reverse())
    expect(await inOrder('name', true)).toEqual(['Sol Ring', 'Gix, Yawgmoth Praetor'])
    // only your own cards have a gain, so all cards come in their usual order instead, the usual way round
    expect(await ask('cards', { ...anyCard, mine: false, sort: 'gain', reversed: true })).toMatchObject({ sort: 'newest', sorts: ['newest', 'value', 'name', 'set'] })
    expect(await ask('cards', { ...anyCard, mine: false, sets: [{ code: 'bro', name: 'The Brothers\' War', year: '2022' }] })).toMatchObject({ count: 1, cards: [{ name: 'Gix, Yawgmoth Praetor' }] })
    const tags = readFileSync(join(import.meta.dirname, '../../Core/catalog/sql/card-tags.txt'), 'utf8').split('\n').map((line) => line.split(' = ')[0])
    for (const { value } of (await ask('filterTags') as { tags: { value: string }[] }[]).flatMap((g) => g.tags)) expect(tags).toContain(value)
    expect(await ask('cards', { ...anyCard, types: ['Creature'] })).toMatchObject({ count: 0 })
    expect(await ask('cardView', 1)).toMatchObject({
      facts: ['#410'], prices: [{ foil: false, paid: 80 }, { foil: true, paid: null }], inCollections: [{ quantity: 3, gain: 60, value: 300, place: 'My collection', line: 'Normal · NM' }], onLists: [], inDecks: [],
      printings: [{ current: true, tile: { copies: 3 } }],
    })
    expect(await ask('tiles', [{ idProduct: 3, foil: true }, { idProduct: 987654, foil: false }])).toMatchObject([{ name: 'Gix, Yawgmoth Praetor', foil: true }])
    expect(await ask('setOf', 3)).toMatchObject([{ name: 'Gix, Yawgmoth Praetor' }])
    await ask('movers', { limit: 5 })

    const made = await ask('makePlace', 'deck', 'Gix') as { id: number }
    await ask('addCards', 'deck', made.id, [{ idProduct: 1, finish: 'nonfoil', quantity: 1, anyPrinting: false }])
    const { sections: [{ rows: [card] }] } = await ask('deckPage', made.id, 'type', 'name') as { sections: { rows: { id: number }[] }[] }
    await ask('changeDeckCard', made.id, card.id, { quantity: 2 })
    await ask('renamePlace', 'deck', made.id, 'Gix again')
    await ask('setDeckFormat', made.id, 'commander')
    expect(await ask('importIntoDeck', made.id, '1 Gix, Yawgmoth Praetor (BRO) 95', false)).toMatchObject({ cards: 1 })
    await ask('importDeck', 'Other', null, '1 Sol Ring (CMM) 410\n1 No Such Card')
    expect(await ask('deckPage', made.id, 'type', 'name')).toMatchObject({
      size: 100, sections: [{ name: 'Creatures', count: 1 }, { name: 'Artifacts', count: 2, valueCents: 200 }], cards: 3, ownAnyPrinting: 2, missing: [{}],
    })
    expect(await ask('deckTiles')).toContainEqual(expect.objectContaining({ name: 'Gix again', cards: '3/100 cards', about: 'Commander' }))
    expect(await ask('exportDeck', made.id)).toContain('Sol Ring')
    await ask('deckPrintings', 'o-ring')
    await ask('deletePlace', 'deck', made.id)

    const { id: binder } = await ask('makePlace', 'collection', 'Binder') as { id: number }
    const { id: wants } = await ask('makePlace', 'list', 'Wants') as { id: number }
    await ask('renamePlace', 'list', wants, 'Wishlist')
    await ask('coverPlace', 'collection', binder, 1)
    const some = { idProduct: 3, finish: 'foil', quantity: 2, anyPrinting: false }
    const added = await ask('addCards', 'collection', binder, [some], []) as { undo: string }
    await ask('addCards', 'list', wants, [{ ...some, anyPrinting: true }])
    expect(await ask('places')).toMatchObject([{ name: 'My collection' }, { name: 'Binder', cards: 2 }, { name: 'Wishlist', cards: 2 }, { kind: 'deck' }])
    expect(await ask('placeView', 'collection', binder)).toMatchObject({ cards: 2, valueCents: 600 })
    expect(await ask('home')).toMatchObject({ collections: [{}, { name: 'Binder', changeCents: 200, tiles: [{ copies: 2 }], allTiles: 1 }], lists: [{ name: 'Wishlist', tiles: [{ from: true }] }] })
    expect(await ask('cardView', 3)).toMatchObject({ inCollections: [{ place: 'Binder' }], onLists: [{ line: 'Any printing · Foil' }] })
    const { cards: [there] } = await ask('cards', { ...anyCard, collection: binder }) as { cards: { nos: number[] }[] }
    await ask('undo', (await ask('moveCards', there.nos, 1) as { undo: string }).undo)
    await ask('removeCards', 'collection', there.nos)
    await ask('undo', added.undo)
    expect(await ask('addView', 1)).toMatchObject({ name: 'Sol Ring', cheapest: 100, printings: [{ label: 'CMM #410', finishes: [{ finish: 'nonfoil', value: 100 }, { finish: 'foil', value: 300 }] }] })
    const other = await ask('makePlace', 'deck', 'Parts') as { id: number }
    await ask('addCards', 'deck', other.id, [{ idProduct: 1, finish: 'nonfoil', quantity: 1, anyPrinting: false }])
    const { id: part } = p.rows(`SELECT id FROM deck_card WHERE deck_id = ${other.id}`)[0]
    expect(await ask('deckFinds', other.id, { ...anyCard, mine: false, q: 'ring' })).toMatchObject({ count: 1, cards: [{ inDeck: 1, tile: { name: 'Sol Ring' } }] })
    await ask('moveInDeck', other.id, [part], 'maybe')
    await ask('deletePlace', 'collection', binder, 1)

    p.write(`INSERT INTO scan_session (name, started_at) VALUES ('Now', '2026-01-01T10:00:00Z');
      INSERT INTO scan (uuid, taken_at, session_id, state) SELECT 'photo-' || value, '2026-01-01T10:00:00Z', (SELECT MAX(id) FROM scan_session), IIF(value = 3, 'new', 'pending') FROM json_each('[1, 2, 3]')`)
    const [a, b] = p.rows('SELECT id FROM scan ORDER BY id').map((r) => r.id)
    await ask('removeScans', [b])
    p.write("INSERT INTO scan_guess SELECT MIN(id), 'gix', 'Sol Ring' FROM scan")
    expect(await ask('scanToCheck', a)).toMatchObject({ card: { state: 'card' }, options: [{ name: 'Gix, Yawgmoth Praetor', label: 'BRO 95', valueCents: 100 }], search: 'Sol Ring' })
    expect(await ask('scanFinds', 'ring')).toMatchObject([{ name: 'Sol Ring', printings: [{ printingId: 'ring' }] }])
    await ask('chooseCard', a, 'ring', 'nonfoil')
    expect(await ask('scanned')).toMatchObject({
      count: 2, session: { name: 'Now', open: true, cards: 2, toCheck: 0, valueCents: 100 }, cards: [{ state: 'reading', uuid: 'photo-3' }, { state: 'ready', name: 'Sol Ring', printing: 'CMM 410', finish: 'nonfoil' }],
    })
    const { id: next } = await ask('splitScanSession', a) as { id: number }, { sessions: [{ id: now }] } = await ask('scanned') as { sessions: { id: number }[] }
    await ask('renameScanSession', next, 'Next')
    await ask('newScanSession')
    await ask('openScanSession', now)
    expect(await ask('sessionPage', next)).toMatchObject({ session: { name: 'Next', cards: 2 }, deckName: 'Next', leaders: [], collectionId: null })
    const how = { repeatsToo: false, owned: 'leave' }
    expect(await ask('scanPlan', [a], how)).toEqual({ adds: 0, twice: 0, have: 1 })
    expect(await ask('acceptScans', [a], { ...how, owned: 'again' }, { collection: 1, condition: 'NM' }, { name: 'Scanned', commanders: [] })).toMatchObject({ added: 1, moved: 0 })
    await ask('joinScanSessions', next, now)
    await ask('removeScanSession', now)

    expect(await ask('cloudAt', 'cards')).toBeNull()
    expect(await ask('cloudAt', 'github.com/you/cards')).toMatchObject({ name: 'github.com/you/cards' })
    expect(await ask('cloudConnect', 'github.com/you/cards')).toMatchObject({ step: 'done' })
    expect(await ask('cloud')).toMatchObject({ state: 'on' })
    await ask('addCards', 'collection', 1, [some])
    expect(await ask('cloudWaits')).toBe(true)
    await ask('cloudSync')
    expect(await ask('cloudWaits')).toBe(false)
    await ask('cloudLeave')
    expect(await ask('cloudConnect', 'github.com/you/cards')).toMatchObject({ step: 'choose' })
    await ask('cloudChoose', 'both')
    expect(model.rules.map((r) => r.name).filter((name) => !asked.has(name))).toEqual([])
  })

  it('says why it refuses something', async () => {
    await expect(run('cardView', 12345)).rejects.toThrow(/./)
    await expect(run('changeDeckCard', 99, 1, {})).rejects.toThrow('No such card in this deck')
  })
})
