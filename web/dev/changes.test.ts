import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { DatabaseSync } from 'node:sqlite'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { importOrders, orders, setOrderStatus } from '../src/phone/orders'
import { acceptPending, declinePending, entries, itemsForProduct, pending } from '../src/phone/collection'
import { change, connectDatabase, query } from '../src/phone/db'
import { changeDeckCard, deck, exportDeck, importDeck, importIntoDeck, setDeckFormat } from '../src/phone/decks'
import { addCards, deletePlace, listRows, makePlace, moveCards, moveInDeck, places, removeCards, undo } from '../src/phone/places'
import { cards, type CardsAsked } from '../src/native/pages/cards'
import { home } from '../src/native/pages/home'
import { sessionPage } from '../src/native/pages/scans'
import { acceptScans, chooseCard, joinScanSessions, newScanSession, openScanSession, removeScanSession, removeScans, renameScanSession, scanPlan, scanSessions, splitScanSession, waitingScans } from '../src/phone/scans'
import { makePhone, own, program } from './phone'

const phone = () => makePhone([
  { id: 'ring', oracle: 'o-ring', name: 'Sol Ring', set: 'cmm', number: '410' },
  { id: 'ring-foil', oracle: 'o-ring', name: 'Sol Ring', set: 'pcmm', number: '410p', finishes: 'foil' },
  { id: 'gix', oracle: 'o-gix', name: 'Gix, Yawgmoth Praetor', set: 'bro', number: '95', type: 'Legendary Creature — Phyrexian Praetor' },
  { id: 'swamp', oracle: 'o-swamp', name: 'Swamp', set: 'bro', number: '272', type: 'Basic Land — Swamp' },
  { id: 'digital', oracle: 'o-dig', name: 'Not On Cardmarket', set: 'xyz', number: '1' },
], [{ id: 1, printing: 'ring' }, { id: 2, printing: 'ring-foil', finish: 'foil' }, { id: 3, printing: 'gix' }, { id: 4, printing: 'swamp' }])

const HEADER = 'OrderID;Username;Name;Street;City;Country;Is Professional;VAT Number;Date of Purchase;Article Count;Merchandise Value;Shipment Costs;'
  + 'Trustee service fee;Total Value;Currency;Description;Product ID;Localized Product Name'
const order = (id: string, articles: string[], products: number[]) =>
  [id, 'seller-name', 'Real Name', 'Street 1', 'City', 'Denmark', '', '', '2026-01-10 12:00:00', products.length, '4,00', '1,50', '0,10', '5,60', 'EUR',
    articles.join(' | '), products.join(' | '), ''].join(';')
const twoRings = order('9001', ['2x Sol Ring (Commander Masters) - 410 - Uncommon - NM - English - 0,80 EUR', '1x 100 Sleeves - English - 2,40 EUR'], [1, 99])
const gix = order('9002', ['1x Gix, Yawgmoth Praetor (The Brothers\' War) - 95 - Mythic - EX - English - Foil - 5,00 EUR'], [3])

describe.skipIf(!existsSync(program))('Changes on the phone', () => {
  let p: ReturnType<typeof phone>
  let bridge: ReturnType<typeof p.start>
  beforeEach(() => {
    p = phone()
    bridge = p.start()
    connectDatabase(bridge)
  })
  afterEach(() => {
    bridge.stop()
    p.remove()
  })
  const owned = async () => (await entries()).map((e) => `${e.quantity} ${e.card.name}${e.foil ? ' foil' : ''}`).toSorted()

  const card = (idProduct: number, more = {}) => ({ idProduct, finish: 'nonfoil' as const, quantity: 1, anyPrinting: false, ...more })

  describe('collection', () => {
    it('keeps every copy as a card of its own, and shows equal ones as one line', async () => {
      await addCards('collection', 1, [card(1, { quantity: 3, unitPriceCents: 80 })])
      expect(await itemsForProduct(1)).toMatchObject([{ quantity: 3, unitPriceCents: 80, condition: 'EX' }])
      const ids = p.rows('SELECT id FROM copy').map((r) => r.id)
      expect(new Set(ids).size).toBe(3)
      expect(ids.every((x) => /^[0-9a-f]{20}$/.test(String(x)))).toBe(true)
    })

    it('takes away copies of one line without touching the others', async () => {
      await addCards('collection', 1, [card(1, { quantity: 3, unitPriceCents: 80 }), card(1, { quantity: 2, unitPriceCents: 500, condition: 'NM' })])
      const [line] = await itemsForProduct(1)
      await removeCards('collection', line.nos.slice(1))
      expect((await itemsForProduct(1)).map((i) => [i.quantity, i.unitPriceCents, i.condition])).toEqual([[1, 80, 'EX'], [2, 500, 'NM']])
      // gone cards stay in the file, so that merging with another phone doesn't bring them back
      expect(p.rows('SELECT COUNT(*) AS n FROM copy WHERE gone_at IS NOT NULL')[0].n).toBe(2)
    })
  })

  describe('collections and lists', () => {
    const where = async () => (await places()).map((p) => `${p.kind} ${p.name} ${p.cards}`)
    const asked: CardsAsked = { mine: true, q: '', reversed: false, colors: '', colorWay: 'has', types: [], rarities: [], sets: [], tags: [], finish: 'all', gain: 'all', bought: 'ANY', everyPrinting: false, table: false, limit: 60 }

    it('has every card in one collection, the first unless told otherwise', async () => {
      await own(1, 3)
      expect(await where()).toEqual(['collection My collection 3'])
      const binder = (await makePlace('collection', ' Binder ')).id
      await addCards('collection', binder, [card(1, { quantity: 2, condition: 'NM' }), card(3, { finish: 'foil' })])
      expect(await where()).toEqual(['collection My collection 3', 'collection Binder 3'])
      expect((await cards({ ...asked, collection: binder })).cards.map((t) => [t.name, t.foil, t.copies])).toEqual([['Gix, Yawgmoth Praetor', true, 1], ['Sol Ring', false, 2]])
      expect((await cards({ ...asked, collection: binder, q: 'gix' })).count).toBe(1)
      const { collections, valueCents } = await home()
      expect(collections.map((c) => c.valueCents)).toEqual([300, 500])
      expect(valueCents).toBe(800)

      const [first] = await itemsForProduct(1)
      const moved = await moveCards(first.nos.slice(0, 1), binder)
      expect(await where()).toEqual(['collection My collection 2', 'collection Binder 4'])
      await undo(moved.undo)
      expect(await where()).toEqual(['collection My collection 3', 'collection Binder 3'])
    })

    it('takes back what was added and removed', async () => {
      const added = await addCards('collection', 1, [card(1, { quantity: 2 }), card(3)])
      await undo((await addCards('collection', 1, [card(2)])).undo)
      expect(p.rows('SELECT foil FROM copy WHERE id_product = 2')).toEqual([{ foil: 1 }]) // only sold as foil
      expect(added.count).toBe(3)
      const nos = (await itemsForProduct(1))[0].nos
      const removed = await removeCards('collection', nos)
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor'])
      await undo(removed.undo)
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor', '2 Sol Ring'])
      await undo(added.undo)
      expect(await owned()).toEqual([])
    })

    it('deletes a collection only once its cards have another, and never the last', async () => {
      await own(1, 2)
      const binder = (await makePlace('collection', 'Binder')).id
      await addCards('collection', binder, [card(3)])
      await expect(deletePlace('collection', 1)).rejects.toThrow('need another collection')
      await deletePlace('collection', 1, binder)
      expect(await where()).toEqual(['collection Binder 3'])
      await own(4)
      expect(await where()).toEqual(['collection Binder 4'])
      await expect(change([{ sql: 'DELETE FROM collection' }])).rejects.toThrow()
    })

    it('counts a card once on a list, whichever printing it was added by, and moves it to a collection', async () => {
      const wants = (await makePlace('list', '')).id
      await addCards('list', wants, [card(1, { anyPrinting: true, finish: 'any' })])
      const again = await addCards('list', wants, [card(2, { anyPrinting: true, finish: 'any' }), card(3)])
      expect(await where()).toEqual(['collection My collection 0', 'list New list 3'])
      const { cards: tiles } = await cards({ ...asked, mine: false, list: wants })
      expect(tiles.map((t) => [t.name, t.setName, t.copies, t.value, t.from])).toEqual([['Gix, Yawgmoth Praetor', 'BRO', 1, 100, false], ['Sol Ring', 'Any printing', 2, 100, true]])
      expect((await cards({ ...asked, mine: false, list: wants, q: 'gix' })).count).toBe(1)
      expect(await owned()).toEqual([])
      const got = await addCards('collection', 1, [card(1)], tiles[1].nos)
      expect(await where()).toEqual(['collection My collection 1', 'list New list 1'])
      await undo(got.undo)
      expect(await where()).toEqual(['collection My collection 0', 'list New list 3'])
      await undo(again.undo)
      expect(await listRows()).toMatchObject([{ idProduct: 1, quantity: 1, anyPrinting: true, finish: 'any' }])
      await deletePlace('list', wants)
      expect(await listRows()).toEqual([])
    })

    it('moves cards between the parts of a deck, and back', async () => {
      const { id } = await makePlace('deck', 'Gix')
      await addCards('deck', id, [card(1, { quantity: 2 }), card(3, { board: 'commander' }), card(1, { board: 'maybe' })])
      const lines = async () => (await deck(id)).cards.map((c) => `${c.board} ${c.quantity} ${c.scryfallId}`)
      const before = await lines()
      expect(before).toEqual(['commander 1 gix', 'main 2 ring', 'maybe 1 ring'])
      const moved = await moveInDeck(id, (await deck(id)).cards.map((c) => c.id), 'maybe')
      expect(await lines()).toEqual(['maybe 1 gix', 'maybe 3 ring'])
      await undo(moved.undo)
      expect(await lines()).toEqual(before)
      const removed = await removeCards('deck', (await deck(id)).cards.map((c) => c.id))
      expect(removed.count).toBe(4)
      await undo(removed.undo)
      expect(await lines()).toEqual(before)
    })
  })

  describe('orders', () => {
    it('imports orders once, without the seller, and asks before adding the cards', async () => {
      expect(await importOrders('a.csv', [HEADER, twoRings].join('\n'))).toMatchObject({ added: 1, duplicates: 0, message: '1 new order (2 articles)' })
      expect(await importOrders('b.csv', [HEADER, twoRings, gix].join('\n'))).toMatchObject({ added: 1, duplicates: 1 })
      expect(await importOrders('b.csv', [HEADER, twoRings, gix].join('\n'))).toMatchObject({ added: 0, duplicates: 2, fileId: null })
      const everything = JSON.stringify(['purchase_order', 'order_line', 'source_file'].map((t) => p.rows(`SELECT * FROM ${t}`)))
      expect(everything).not.toMatch(/seller-name|Real Name|Street 1|Denmark/)
      expect(await owned()).toEqual([])
      expect(await pending()).toMatchObject({ lines: 2, cards: 3 })
      expect(await acceptPending()).toEqual({ added: 2 })
      expect(await acceptPending()).toEqual({ added: 0 })
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor foil', '2 Sol Ring'])
    })

    it("remembers a no, and doesn't ask again", async () => {
      await importOrders('a.csv', [HEADER, twoRings].join('\n'))
      expect(await declinePending()).toEqual({ declined: 1 })
      expect(await pending()).toMatchObject({ lines: 0 })
      expect(await owned()).toEqual([])
    })

    it('sets the cards of a refunded order aside, and brings them back', async () => {
      await importOrders('a.csv', [HEADER, twoRings, gix].join('\n'))
      await acceptPending()
      await setOrderStatus('9001', 'REFUNDED', 'fake')
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor foil'])
      expect((await orders()).find((o) => o.orderId === '9001')).toMatchObject({ status: 'REFUNDED', statusNote: 'fake', collectionCards: 2 })
      await setOrderStatus('9001', null)
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor foil', '2 Sol Ring'])
    })

    it('leaves nothing behind of a file it cannot read', async () => {
      await expect(importOrders('a.csv', [HEADER, twoRings, order('9003', ['nonsense'], [1])].join('\n'))).rejects.toThrow(/nonsense/)
      expect(await orders()).toEqual([])
      expect(p.rows('SELECT * FROM source_file')).toEqual([])
    })
  })

  describe('decks', () => {
    it('adds, moves, merges and removes cards', async () => {
      const { id } = await makePlace('deck', ' Gix ')
      await addCards('deck', id, [card(1)])
      await addCards('deck', id, [card(1, { quantity: 2 }), card(2)])
      const foil = (await deck(id)).cards.find((c) => c.scryfallId === 'ring-foil')!
      expect(foil.finish).toBe('foil') // the only one it comes in
      await changeDeckCard(id, foil.id, { scryfallId: 'ring', finish: 'nonfoil' }) // now the same row as the other
      const lines = async () => (await deck(id)).cards.map((c) => `${c.board} ${c.quantity} ${c.scryfallId} ${c.finish}`)
      expect(await lines()).toEqual(['main 4 ring nonfoil'])
      const [row] = (await deck(id)).cards
      await changeDeckCard(id, row.id, { quantity: 0 })
      expect(await lines()).toEqual([])
    })

    it('has one commander: another one sends the first back into the deck', async () => {
      const { id } = await makePlace('deck', 'Gix')
      await addCards('deck', id, [card(1), card(3, { board: 'commander' })])
      const ring = (await deck(id)).cards.find((c) => c.scryfallId === 'ring')!
      await changeDeckCard(id, ring.id, { board: 'commander' })
      expect((await deck(id)).cards.map((c) => `${c.board} ${c.scryfallId}`)).toEqual(['commander ring', 'main gix'])
      await changeDeckCard(id, (await deck(id)).cards[0].id, { quantity: 2 }) // stays the commander
      expect((await deck(id)).cards.map((c) => `${c.board} ${c.quantity} ${c.scryfallId}`)).toEqual(['commander 2 ring', 'main 1 gix'])
    })

    it('has a commander only in a format with one: another format sends it back into the deck', async () => {
      const { id } = await makePlace('deck', 'Gix'), cards = async () => (await deck(id)).cards.map((c) => `${c.board} ${c.quantity} ${c.scryfallId}`)
      await addCards('deck', id, [card(3), card(3, { board: 'commander' })])
      await setDeckFormat(id, 'duel')
      expect(await cards()).toEqual(['commander 1 gix', 'main 1 gix'])
      await setDeckFormat(id, 'modern')
      expect(await cards()).toEqual(['main 2 gix'])
      expect((await places()).at(-1)).toMatchObject({ name: 'Gix', led: false })
      const row = (await deck(id)).cards[0].id
      await changeDeckCard(id, row, { board: 'commander' })
      await moveInDeck(id, [row], 'commander')
      await addCards('deck', id, [card(1, { board: 'commander' })])
      await importIntoDeck(id, 'Commander\n1 Gix, Yawgmoth Praetor (BRO) 95', false)
      expect(await cards()).toEqual(['main 3 gix', 'main 1 ring'])
    })

    it('reads a list with a commander, says what it did not find, and gives the same list back', async () => {
      const text = 'Commander\n1 Gix, Yawgmoth Praetor (BRO) 95\n\nDeck\n1 Sol Ring (CMM) 410 *F*\n30 Swamp (BRO) 272\n1 No Such Card'
      const made = await importDeck({ name: 'Gix', format: 'commander', text })
      expect(made).toMatchObject({ cards: 32, problems: [{ raw: '1 No Such Card' }] })
      expect((await deck(made.deckId)).summary).toMatchObject({ cards: 32, commanders: ['Gix, Yawgmoth Praetor'] })
      const list = await exportDeck(made.deckId)
      await importIntoDeck(made.deckId, list, true)
      expect(await exportDeck(made.deckId)).toBe(list)
    })
  })

  describe('scanned cards', () => {
    const scan = (uuid: string, printing: string | null, more: { finish?: string; versions?: string; state?: string } = {}) => p.write(`
      INSERT INTO scan (uuid, session_id, taken_at, printing_id, finish, version_options, state)
      VALUES ('${uuid}', (SELECT id FROM scan_session WHERE ended_at IS NULL), '2026-12-24T10:00:00Z', ${printing ? `'${printing}'` : 'NULL'},
              ${more.finish ? `'${more.finish}'` : 'NULL'}, ${more.versions ? `'${more.versions}'` : 'NULL'}, '${more.state ?? 'pending'}')`)

    const ids = async () => (await waitingScans()).map((s) => s.id)
    const sessions = async () => (await scanSessions()).map((s) => `${s.name}${s.open ? ' open' : ''}`)
    const cardsOf = async (session: number) => (await waitingScans()).filter((s) => s.sessionId === session).map((s) => s.uuid)
    const plain = { repeatsToo: false, owned: 'leave' as const }, into = { collection: 1, condition: 'NM' }

    it('adds what is ready, as a deck too, and only once; the rest follows to the same place', async () => {
      await newScanSession()
      await own(1)
      for (const [uuid, printing] of [['a', 'gix'], ['b', 'ring'], ['c', 'ring-foil'], ['d', null], ['e', 'digital'], ['f', 'swamp'], ['g', 'swamp']] as const) scan(uuid, printing)
      p.write("INSERT INTO scan_guess SELECT id, 'gix,swamp', 'Gix' FROM scan WHERE uuid = 'd'")
      expect((await waitingScans()).map((s) => [s.uuid, s.state, s.finish, s.idProduct, s.options.length])).toEqual([
        ['a', 'ready', 'nonfoil', 3, 0], ['b', 'ready', 'nonfoil', 1, 0], ['c', 'ready', 'foil', 2, 0], ['d', 'card', null, null, 2], ['e', 'unsold', 'nonfoil', null, 0],
        ['f', 'ready', 'nonfoil', 4, 0], ['g', 'ready', 'nonfoil', 4, 0]])
      const all = await ids(), [{ id }] = await scanSessions()
      expect(await sessionPage(id)).toMatchObject({ leaders: [all[0]], deckName: 'Gix deck', session: { cards: 7, toCheck: 2 } })
      expect(await scanPlan(all, plain)).toEqual({ adds: 4, twice: 0, have: 1 })
      const done = await acceptScans(all, plain, into, { name: 'Gix deck', format: 'commander', commanders: [all[0]] })
      expect(done).toMatchObject({ added: 4, moved: 0 })
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor', '1 Sol Ring', '1 Sol Ring foil', '2 Swamp'])
      expect((await deck(done.deckId!)).cards.map((x) => `${x.board} ${x.quantity} ${x.name}`).toSorted()).toEqual(['commander 1 Gix, Yawgmoth Praetor', 'main 1 Sol Ring', 'main 1 Sol Ring', 'main 2 Swamp'])
      await expect(acceptScans(all, plain, into)).rejects.toThrow('no longer waiting')
      expect(await ids()).toEqual([all[3], all[4]])
      expect(await scanSessions()).toMatchObject([{ open: false, collectionId: 1, deckId: done.deckId }])
      await chooseCard(all[3], 'gix', 'foil')
      expect((await waitingScans())[0]).toMatchObject({ state: 'ready', finish: 'foil' })
    })

    it('takes a card scanned twice in a row for one, unless you say so', async () => {
      await newScanSession()
      for (const u of ['a', 'b', 'c']) scan(u, 'ring')
      scan('d', 'gix')
      scan('e', 'ring')
      const all = await ids()
      expect(await scanPlan(all, plain)).toEqual({ adds: 3, twice: 2, have: 0 })
      expect(await scanPlan(all.slice(1), plain)).toEqual({ adds: 3, twice: 1, have: 0 })
      expect(await scanPlan(all, { ...plain, repeatsToo: true })).toEqual({ adds: 5, twice: 2, have: 0 })
      await acceptScans(all, plain, into)
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor', '2 Sol Ring'])
      expect(await ids()).toEqual([])
    })

    it('leaves, moves or adds again what you have already', async () => {
      const binder = (await makePlace('collection', 'Binder')).id, there = async () => (await places()).map((x) => x.cards)
      await own(1, 2)
      await addCards('collection', binder, [card(1)])
      const fill = async () => {
        await newScanSession()
        for (const u of ['1', '2', '3', '4']) {
          scan(crypto.randomUUID(), 'ring')
          scan(crypto.randomUUID(), 'gix', { finish: u === '1' ? 'nonfoil' : 'foil' })
        }
        return ids()
      }
      // four rings, of which you have three; the one in the binder stays, one of the two others isn't needed
      expect(await scanPlan(await fill(), plain)).toEqual({ adds: 5, twice: 0, have: 3 })
      await undo((await addCards('collection', 1, [card(4)])).undo)
      const all = await ids(), two = all.filter((_, i) => i % 2 === 0).slice(0, 2)
      expect(await acceptScans(two, { ...plain, owned: 'move' }, { ...into, collection: binder })).toEqual({ added: 0, moved: 1, deckId: null })
      expect(await there()).toEqual([1, 2])
      expect(await acceptScans(all.filter((i) => !two.includes(i)).slice(-2), { ...plain, owned: 'again' }, { ...into, collection: binder })).toMatchObject({ added: 2, moved: 0 })
      expect(await there()).toEqual([1, 4])
    })

    it('asks for the version until it is picked', async () => {
      await newScanSession()
      scan('a', 'ring', { versions: 'ring,ring-foil' })
      const [s] = await waitingScans()
      expect([s.state, s.options.map((v) => v.id)]).toEqual(['printing', ['ring', 'ring-foil']])
      expect(await scanPlan([s.id], plain)).toEqual({ adds: 0, twice: 0, have: 0 })
      await chooseCard(s.id, 'ring', null)
      expect((await waitingScans())[0]).toMatchObject({ state: 'ready', finish: 'nonfoil', options: [] })
    })

    it('has one open session, and goes on with an old one', async () => {
      await newScanSession()
      await newScanSession() // the first is still empty
      expect(await sessions()).toEqual(['Session 1 open'])
      scan('a', 'ring')
      await newScanSession()
      scan('b', null, { state: 'new' })
      expect(await sessions()).toEqual(['Session 2 open', 'Session 1'])
      const [two, one] = (await scanSessions()).map((s) => s.id)
      await openScanSession(one)
      expect(await sessions()).toEqual(['Session 2', 'Session 1 open'])
      await renameScanSession(one, ' Gix ')
      await removeScanSession(two)
      expect(await sessions()).toEqual(['Gix open'])
      await removeScans(await ids())
      expect(await sessions()).toEqual(['Gix open'])
      expect(p.rows('SELECT DISTINCT state FROM scan')).toEqual([{ state: 'skipped' }])
    })

    it('splits a session and joins it again', async () => {
      await newScanSession()
      for (const u of ['a', 'b', 'c']) scan(u, 'ring')
      const [{ id: first }] = await scanSessions(), { id: made } = await splitScanSession((await ids())[1])
      expect(await sessions()).toEqual(['Session 2 open', 'Session 1'])
      expect([await cardsOf(first), await cardsOf(made)]).toEqual([['a'], ['b', 'c']])
      await joinScanSessions(made, first)
      expect(await sessions()).toEqual(['Session 1 open'])
      expect(await cardsOf(first)).toEqual(['a', 'b', 'c'])
      await newScanSession()
      scan('d', 'gix')
      await splitScanSession((await ids())[2]) // of an old one: the open one stays open
      expect(await sessions()).toEqual(['Session 3', 'Session 2 open', 'Session 1'])
    })

    it('refuses to add a card twice, or to bring back one that is done', async () => {
      await newScanSession()
      scan('a', 'ring')
      await acceptScans(await ids(), plain, into)
      for (const to of ["state = 'pending', copy_no = NULL", "state = 'new', copy_no = NULL", "state = 'skipped'", 'copy_no = copy_no + 1']) {
        expect(() => p.write(`UPDATE scan SET ${to}`), to).toThrow(/no longer waiting/)
      }
    })
  })

  describe('backup', () => {
    const everything = () => ['copy', 'purchase_order', 'order_line', 'deck', 'deck_card', 'scan', 'scan_session', 'scan_guess', 'session_place', 'link_override', 'source_file', 'price_history', 'collection', 'copy_place', 'card_list', 'list_card']
      .map((t) => p.rows(`SELECT * FROM ${t}`))
    const fill = async () => {
      await importOrders('a.csv', [HEADER, twoRings, gix].join('\n'))
      await acceptPending()
      await importDeck({ name: 'Gix', text: '1 Sol Ring' })
      await newScanSession()
      const binder = await makePlace('collection', 'Binder'), wants = await makePlace('list', 'Wants')
      await moveCards((await itemsForProduct(1))[0].nos, binder.id)
      await addCards('list', wants.id, [{ idProduct: 4, finish: 'any', quantity: 1, anyPrinting: true }])
    }

    it('gives everything back, on this phone or another, and starts over from there', async () => {
      await fill()
      const before = everything()
      await bridge.save(p.file('copy.fortmox'))
      await own(4, 7)
      await removeCards('collection', (await itemsForProduct(1))[0].nos)
      await bridge.restore(p.file('copy.fortmox'))
      expect(everything()).toEqual(before)
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor foil', '2 Sol Ring'])
      await own(1, 1, true)
      expect(await owned()).toHaveLength(3)
    })

    it('leaves your cards alone when the file is something else, cut off or from an app that knew less', async () => {
      await fill()
      const before = everything()
      await bridge.save(p.file('good'))
      writeFileSync(p.file('text'), 'hello, this is not a database at all')
      writeFileSync(p.file('short'), readFileSync(p.file('good')).subarray(0, 60_000))
      await expect(bridge.restore(p.file('text'))).rejects.toThrow(/isn't a Fort Mox backup/)
      await expect(bridge.restore(p.file('short'))).rejects.toThrow()
      await expect(bridge.restore(p.file('missing'))).rejects.toThrow()
      expect(everything()).toEqual(before)
      const older = new DatabaseSync(p.file('good'))
      older.exec('DROP TABLE scan; DROP TABLE scan_session; DROP VIEW placed_item; DROP TABLE copy_place; DROP TABLE collection; DROP TABLE list_card; DROP TABLE card_list; ALTER TABLE copy DROP COLUMN for_trade')
      older.close()
      await bridge.restore(p.file('good'))
      expect(await owned()).toEqual(['1 Gix, Yawgmoth Praetor foil', '2 Sol Ring'])
      expect(await scanSessions()).toEqual([])
      expect(await places()).toMatchObject([{ name: 'My collection', cards: 3 }, { kind: 'deck' }])
    })
  })

  describe('a phone that stops half-way', () => {
    const add = (id: string, note: string) => bridge.change(JSON.stringify({
      id, steps: ['first', 'second'].map((part) => ({
        sql: 'INSERT INTO copy (id_product, condition, acquired_on, added_at, note, language) VALUES (1, \'NM\', \'2026-01-01\', \'2026-01-01\', :note, :part)',
        params: { note, part },
      })),
    }))

    it('does a change that is sent twice once', async () => {
      expect(await add('same', 'x')).toBe(await add('same', 'x'))
      expect(p.rows('SELECT note FROM copy')).toHaveLength(2)
    })

    it('does nothing at all when one step is refused', async () => {
      await expect(change([
        { sql: "INSERT INTO deck (name, created_at, updated_at) VALUES ('x', '', '')" }, { sql: 'INSERT INTO deck (nothing) VALUES (1)' },
      ])).rejects.toThrow()
      expect(await query('SELECT * FROM deck')).toEqual([])
    })

    it('never lets a question change something', async () => {
      await expect(query("INSERT INTO deck (name, created_at, updated_at) VALUES ('x', '', '')")).rejects.toThrow()
    })

    it('has every saved change exactly once after being killed 20 times while saving', async () => {
      const saved: string[] = [], asked: string[] = []
      for (let round = 0; round < 20; round++) {
        const running = Array.from({ length: 40 }, (_, i) => {
          const id = `${round}-${i}`
          asked.push(id)
          return add(id, id).then(() => { saved.push(id) }, () => {})
        })
        await new Promise((r) => setTimeout(r, 3 + Math.random() * 25))
        bridge.kill()
        await Promise.all(running)
        bridge = p.start()
        connectDatabase(bridge)
        // the screens never heard about the last ones, and send them again
        await Promise.all(asked.slice(-40).filter((id) => !saved.includes(id) && Math.random() < 0.5).map((id) => add(id, id).then(() => { saved.push(id) })))
      }
      const found = new Map(p.rows('SELECT note, COUNT(*) AS n, COUNT(DISTINCT language) AS parts FROM copy GROUP BY note').map((r) => [r.note, [r.n, r.parts]]))
      expect(saved.length).toBeGreaterThan(50)
      expect(saved.filter((id) => String(found.get(id)) !== '2,2')).toEqual([])
      // one that was never confirmed may be there, but whole
      expect([...found.values()].filter((f) => String(f) !== '2,2')).toEqual([])
      expect(p.rows('PRAGMA integrity_check')).toEqual([{ integrity_check: 'ok' }])
    }, 60_000)
  })
})
