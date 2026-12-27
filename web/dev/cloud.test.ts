import { execFileSync, spawn, type ChildProcess } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir, userInfo } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { cloud, cloudChoose, cloudConnect, cloudLeave, cloudSync, cloudWaits, connectGit } from '../src/phone/cloud/cloud'
import { acceptPending, pending } from '../src/phone/collection'
import { change, connectDatabase } from '../src/phone/db'
import { deck, importDeck } from '../src/phone/decks'
import { importOrders, orders, setOrderStatus } from '../src/phone/orders'
import { addCards, deletePlace, listRows, makePlace, moveCards, places, removeCards, renamePlace, type PlaceKind } from '../src/phone/places'
import { makePhone, program } from './phone'

const HEADER = 'OrderID;Username;Name;Street;City;Country;Is Professional;VAT Number;Date of Purchase;Article Count;Merchandise Value;Shipment Costs;'
  + 'Trustee service fee;Total Value;Currency;Description;Product ID;Localized Product Name'
const csv = (id: string, ...cards: [string, number][]) => [HEADER, [id, 'seller-name', 'Real Name', 'Street 1', 'City', 'Denmark', '', '', '2026-01-10 12:00:00', cards.length, '4,00',
  '1,50', '0,10', '5,60', 'EUR', cards.map(([c]) => c).join(' | '), cards.map(([, p]) => p).join(' | '), ''].join(';')].join('\n')
const rings: [string, number] = ['3x Sol Ring (Commander Masters) - 410 - Uncommon - NM - English - 0,80 EUR', 1]
const gix: [string, number] = ['1x Gix, Yawgmoth Praetor (The Brothers\' War) - 95 - Mythic - EX - English - Foil - 5,00 EUR', 3]

const card = (idProduct: number, more = {}) => ({ idProduct, finish: 'nonfoil' as const, quantity: 1, anyPrinting: false, ...more })

function makeOne() {
  const p = makePhone([
    { id: 'ring', oracle: 'o-ring', name: 'Sol Ring', set: 'cmm', number: '410' },
    { id: 'gix', oracle: 'o-gix', name: 'Gix, Yawgmoth Praetor', set: 'bro', number: '95', type: 'Legendary Creature — Phyrexian Praetor' },
    { id: 'swamp', oracle: 'o-swamp', name: 'Swamp', set: 'bro', number: '272', type: 'Basic Land — Swamp' },
  ], [{ id: 1, printing: 'ring' }, { id: 3, printing: 'gix' }, { id: 4, printing: 'swamp' }])
  const key = p.file('key')
  const shown = execFileSync(program, ['key', key], { encoding: 'utf8' }).trim()
  return { ...p, shown, bridge: p.start(key) }
}
type Phone = ReturnType<typeof makeOne>

describe.skipIf(!existsSync(program))('The cloud backup', () => {
  let folder: string, repo: string, phones: Phone[]
  /** Where requests to the server really go, and what happens just before. */
  let before: (request: { do: string }) => void
  const git = (...words: string[]) => execFileSync('git', ['-C', repo, '-c', 'user.name=x', '-c', 'user.email=x@x', ...words], { encoding: 'utf8' })

  beforeEach(() => {
    folder = mkdtempSync(join(tmpdir(), 'fort-mox-git-'))
    repo = join(folder, 'cards.git')
    execFileSync('git', ['init', '-q', '--bare', '-b', 'main', repo])
    phones = []
    before = () => {}
  })
  afterEach(() => {
    for (const p of phones) { p.bridge.stop(); p.remove() }
    rmSync(folder, { recursive: true })
  })

  /** From here on, everything happens on this phone. */
  const on = (p: Phone) => {
    connectDatabase(p.bridge)
    connectGit((text) => {
      const request = JSON.parse(text) as { do: string; url?: string }
      before(request)
      return p.bridge.git(JSON.stringify({ ...request, ...(request.url ? { url: repo } : {}) }))
    })
  }
  const newPhone = () => {
    const p = makeOne()
    phones.push(p)
    on(p)
    return p
  }
  const ADDRESS = 'https://github.com/you/cards'
  const inRepo = (file: string) => git('show', `main:fort-mox/${file}`)
  const cards = (p: Phone) => p.rows(`SELECT c.id_product || ' ' || l.name || IIF(o.id IS NULL, ' set aside', '') AS t FROM copy c LEFT JOIN copy_place p ON p.copy_no = c.no
    JOIN collection l ON l.id = COALESCE(p.collection_id, (SELECT MIN(id) FROM collection))
    LEFT JOIN owned_item o ON o.id = c.no WHERE gone_at IS NULL ORDER BY 1`).map((r) => r.t)
  const where = async (kind: PlaceKind) => (await places()).filter((x) => x.kind === kind).map((x) => `${x.name} ${x.cards}`).sort()
  /** Two phones with the same backup: three rings and a Gix in "My collection". */
  const two = async () => {
    const a = newPhone()
    await addCards('collection', 1, [card(1, { quantity: 3, unitPriceCents: 80 }), card(3)])
    await cloudConnect(ADDRESS)
    const b = newPhone()
    await cloudConnect(ADDRESS)
    return [a, b]
  }
  const syncAll = async (...order: Phone[]) => { for (const p of order) { on(p); await cloudSync() } }
  const nos = (p: Phone, product: number) => p.rows(`SELECT no FROM copy WHERE gone_at IS NULL AND id_product = ${product} ORDER BY id`).map((r) => Number(r.no))

  it('saves everything but the orders, as numbers, and a new phone gets it all without a question', async () => {
    const a = newPhone()
    await importOrders('o.csv', csv('9001', rings))
    await acceptPending()
    const binder = (await makePlace('collection', 'Binder')).id, wants = (await makePlace('list', 'Wants')).id
    await addCards('collection', binder, [card(3, { finish: 'foil', unitPriceCents: 500 })])
    await addCards('list', wants, [card(4, { anyPrinting: true, finish: 'any', quantity: 2 })])
    await importDeck({ name: 'Gix', text: '1 Gix, Yawgmoth Praetor\n20 Swamp' })
    expect(await cloud()).toEqual({ state: 'off', name: null, keyPage: null })
    expect(await cloudConnect(ADDRESS)).toMatchObject({ step: 'done' })
    expect(await cloud()).toEqual({ state: 'on', name: 'github.com/you/cards', keyPage: 'https://github.com/you/cards/settings/keys/new' })
    const everything = git('grep', '-h', '', 'main')
    for (const secret of ['9001', 'seller', 'Real Name', 'Sol Ring', '2026-01-10 12', 'Swamp']) expect(everything).not.toContain(secret)
    expect(inRepo('cards.jsonl').split('\n').filter((l) => l.includes('"order":"') && l.includes('"paid":80'))).toHaveLength(3)
    expect(git('log', '--format=%an %s', 'main').trim()).toBe('Fort Mox 4 cards')

    const b = newPhone()
    b.write("UPDATE collection SET created_at = '2027-01-01T00:00:00Z'")  // started on another day
    expect(await cloudConnect(ADDRESS)).toMatchObject({ step: 'done' })
    expect(cards(b)).toEqual(cards(a))
    expect(await where('collection')).toEqual(['Binder 1', 'My collection 3'])
    expect(await where('list')).toEqual(['Wants 2'])
    expect((await deck(1)).cards.map((c) => `${c.quantity} ${c.name}`)).toEqual(['1 Gix, Yawgmoth Praetor', '20 Swamp'])
    // nothing changed, so nothing is saved
    await syncAll(b, a, b)
    expect(await cloudWaits()).toBe(false)
    expect(git('rev-list', '--count', 'main').trim()).toBe('1')
  })

  it('puts together what both changed', async () => {
    const [a, b] = await two()
    on(a)
    await addCards('collection', 1, [card(4)])
    await removeCards('collection', nos(a, 1).slice(0, 1))
    await renamePlace('collection', 1, 'Fort')
    expect(await cloudWaits()).toBe(true)
    on(b)
    const box = (await makePlace('collection', 'Box')).id
    await moveCards(nos(b, 1).slice(1, 2), box)
    await addCards('collection', box, [card(3)])
    await syncAll(a, b, a)
    expect(cards(a)).toEqual(['1 Box', '1 Fort', '3 Box', '3 Fort', '4 Fort'])
    expect(cards(b)).toEqual(cards(a))
  })

  it('a removed card stays removed, and one that is only missing from the file comes back', async () => {
    const [a, b] = await two()
    on(a)
    const gone = await removeCards('collection', nos(a, 3))
    await syncAll(a, b)
    expect(cards(b)).toHaveLength(3)
    on(a)
    await change(JSON.parse(gone.undo))
    await syncAll(a, b)
    expect(cards(b)).toHaveLength(4)

    const work = join(folder, 'work')
    execFileSync('git', ['clone', '-q', repo, work])
    writeFileSync(join(work, 'fort-mox/cards.jsonl'), '')
    writeFileSync(join(work, 'README.md'), 'mine')
    execFileSync('git', ['-C', work, 'add', '-A'])
    execFileSync('git', ['-C', work, '-c', 'user.name=x', '-c', 'user.email=x@x', 'commit', '-qm', 'oops'])
    execFileSync('git', ['-C', work, 'push', '-q'])
    await syncAll(b, a)
    expect([cards(a).length, cards(b).length]).toEqual([4, 4])
    expect(inRepo('cards.jsonl').trim().split('\n')).toHaveLength(4)
    expect(git('show', 'main:README.md')).toBe('mine')
  })

  it('keeps a deleted collection when cards were put in it elsewhere, and a deleted list that was changed', async () => {
    const [a, b] = await two()
    on(a)
    const box = (await makePlace('collection', 'Box')).id, wants = (await makePlace('list', 'Wants')).id, old = (await makePlace('list', 'Old')).id
    await addCards('list', wants, [card(4)])
    await addCards('list', old, [card(4)])
    await syncAll(a, b)
    on(a)
    await deletePlace('collection', box, 1)
    await deletePlace('list', wants)
    await deletePlace('list', old)
    on(b)
    const there = await places(), of = (name: string) => there.find((x) => x.name === name)!.id
    await addCards('collection', of('Box'), [card(4)])
    await addCards('list', of('Wants'), [card(4, { quantity: 2 }), card(1)])
    await syncAll(a, b, a)
    for (const p of [a, b]) {
      on(p)
      expect(await where('collection')).toEqual(['Box 1', 'My collection 4'])
      expect(await where('list')).toEqual(['Wants 4'])
    }
    expect((await listRows()).map((r) => r.quantity).sort()).toEqual([1, 3])
  })

  it('has a bought card once, whichever phone read the order and whenever', async () => {
    const a = newPhone(), b = newPhone()
    for (const p of [a, b]) {
      on(p)
      await importOrders('o.csv', csv('9001', rings, gix))
      await acceptPending()
    }
    on(a)
    await removeCards('collection', nos(a, 1).slice(0, 1))
    await cloudConnect(ADDRESS)
    on(b)
    expect(await cloudConnect(ADDRESS)).toMatchObject({ step: 'choose', cards: 3 })
    expect((await cloud()).state).toBe('choosing')
    await cloudChoose('both')
    await syncAll(a)
    expect(cards(a)).toEqual(['1 My collection', '1 My collection', '3 My collection'])
    expect(cards(b)).toEqual(cards(a))

    // a phone that gets the cards first, and the order later
    const c = newPhone()
    await cloudConnect(ADDRESS)
    await importOrders('o.csv', csv('9001', rings, gix))
    expect((await pending()).lines).toBe(0)
    expect(cards(c)).toEqual(cards(a))
    expect((await orders())[0].collectionCards).toBe(3)
    // half known: only the rest is asked for
    const d = newPhone()
    await importOrders('o.csv', csv('9001', rings))
    await change([{ sql: "UPDATE order_line SET collection_status = 'DECLINED'" }])
    await cloudConnect(ADDRESS)
    await importOrders('p.csv', csv('9002', rings))
    expect(await pending()).toMatchObject({ lines: 1, cards: 3 })
    expect(await acceptPending()).toEqual({ added: 1 })
    expect(cards(d)).toHaveLength(6)
  })

  it('sets the cards of a refunded order aside on every phone, with the order or without', async () => {
    const a = newPhone()
    await importOrders('o.csv', csv('9001', rings))
    await acceptPending()
    await cloudConnect(ADDRESS)
    const b = newPhone()
    await cloudConnect(ADDRESS)
    const c = newPhone()
    await importOrders('o.csv', csv('9001', rings))
    await cloudConnect(ADDRESS)
    on(a)
    await setOrderStatus('9001', 'REFUNDED')
    await syncAll(a, b, c)
    expect(cards(b)).toEqual(Array(3).fill('1 My collection set aside'))
    expect(cards(c)).toEqual(cards(b))
    expect((await orders())[0].status).toBe('REFUNDED')
    await setOrderStatus('9001', null)
    await syncAll(c, a, b)
    expect(cards(b)).toEqual(Array(3).fill('1 My collection'))
    on(a)
    expect((await orders())[0].status).toBeNull()
  })

  it('lets a phone that has cards already choose', async () => {
    await two()
    const filled = async () => {
      const p = newPhone()
      await addCards('collection', 1, [card(4, { quantity: 2 })])
      await makePlace('list', 'Mine')
      expect(await cloudConnect(ADDRESS)).toMatchObject({ step: 'choose', cards: 4 })
      expect(await cloudSync()).toMatchObject({ step: 'choose' })
      return p
    }
    const c = await filled()
    await cloudChoose('cloud')
    expect(cards(c)).toEqual(['1 My collection', '1 My collection', '1 My collection', '3 My collection'])
    expect(await where('list')).toEqual([])
    const d = await filled()
    await cloudChoose('both')
    expect(cards(d)).toHaveLength(6)
    expect(await where('collection')).toEqual(['My collection 6'])
    const e = newPhone()
    await addCards('collection', 1, [card(4, { quantity: 2 })])
    await cloudConnect(ADDRESS)
    await cloudChoose('phone')
    expect(cards(e)).toHaveLength(2)
    expect(inRepo('cards.jsonl').trim().split('\n')).toHaveLength(2)
  })

  it('starts over with a choice after a backup file was put back', async () => {
    const [a, b] = await two()
    on(a)
    await a.bridge.save(a.file('old.fortmox'))
    await addCards('collection', 1, [card(4)])
    await syncAll(a, b)
    on(a)
    await a.bridge.restore(a.file('old.fortmox'))
    expect((await cloud()).state).toBe('choosing')
    expect(await cloudWaits()).toBe(false)
    await cloudChoose('both')
    expect(cards(a)).toHaveLength(5)
  })

  it('gets through when another phone is first, and after a push whose answer never came', async () => {
    const [a, b] = await two()
    on(a)
    await addCards('collection', 1, [card(4)])
    on(b)
    await addCards('collection', 1, [card(3)])
    let once = true
    before = (r) => {
      if (r.do !== 'push' || !once) return
      once = false
      const work = join(folder, 'work')
      execFileSync('git', ['clone', '-q', repo, work])
      writeFileSync(join(work, 'x'), 'x')
      execFileSync('git', ['-C', work, 'add', '-A'])
      execFileSync('git', ['-C', work, '-c', 'user.name=x', '-c', 'user.email=x@x', 'commit', '-qm', 'first'])
      execFileSync('git', ['-C', work, 'push', '-q'])
    }
    await cloudSync()
    expect(once).toBe(false)

    on(a)
    let lost = false
    const real = a.bridge.git
    connectGit(async (text) => {
      const request = JSON.parse(text) as { do: string; url?: string }
      const answer = await real(JSON.stringify({ ...request, ...(request.url ? { url: repo } : {}) }))
      if (request.do !== 'push') return answer
      lost = true
      return JSON.stringify({ problem: 'unreachable', said: 'gone' })
    })
    expect(await cloudSync()).toMatchObject({ step: 'away' })
    expect(lost).toBe(true)
    on(a)
    await removeCards('collection', nos(a, 4))
    await syncAll(a, b)
    expect(cards(a)).toEqual(['1 My collection', '1 My collection', '1 My collection', '3 My collection', '3 My collection'])
    expect(cards(b)).toEqual(cards(a))
  })

  it('does not lose what you change while it reads', async () => {
    const [a, b] = await two()
    on(b)
    await addCards('collection', 1, [card(4)])
    await cloudSync()
    on(a)
    let reads = 0
    const query = a.bridge.query
    connectDatabase({
      change: a.bridge.change,
      query: async (r) => {
        const answer = await query(r)
        if (r.includes('link_override') && reads++ === 0) await a.bridge.change(JSON.stringify({ id: 'meanwhile', steps: [{ sql: "UPDATE collection SET name = 'Now'" }] }))
        return answer
      },
    })
    await cloudSync()
    expect(cards(a)).toHaveLength(5)
    expect(cards(a).every((c) => String(c).endsWith('Now'))).toBe(true)
  })

  it('refuses what it can not use, and changes nothing then', async () => {
    const [a] = await two()
    on(a)
    const put = (files: Record<string, string>, message: string) => {
      const work = mkdtempSync(join(folder, 'w'))
      execFileSync('git', ['clone', '-q', repo, work])
      execFileSync('git', ['-C', work, 'rm', '-rq', '.'])
      for (const [name, text] of Object.entries(files)) execFileSync('sh', ['-c', 'mkdir -p "$(dirname "$1")" && printf %s "$2" > "$1"', '-', join(work, name), text])
      execFileSync('git', ['-C', work, 'add', '-A'])
      execFileSync('git', ['-C', work, '-c', 'user.name=x', '-c', 'user.email=x@x', 'commit', '-qm', message])
      execFileSync('git', ['-C', work, 'push', '-q'])
    }
    for (const [files, why] of [
      [{ 'fort-mox/backup.json': '{"format":2}' }, 'newer Fort Mox'],
      [{ 'fort-mox/backup.json': 'x' }, "can't be read"],
      [{ 'fort-mox/backup.json': '{"format":1}', 'fort-mox/cards.jsonl': '{"id":"a","product":"DROP"}' }, 'line 1 of cards.jsonl'],
      [{ readme: 'x' }, 'no longer in github.com/you/cards'],
      [{ 'collection.jsonl': '', 'orders.jsonl': '' }, "desktop app's backup"],
    ] as [Record<string, string>, string][]) {
      put(files, why)
      await expect(cloudSync()).rejects.toThrow(why)
    }
    expect(cards(a)).toHaveLength(4)
    await cloudLeave()
    expect((await cloud()).state).toBe('off')
  })

  it('always ends up the same on every phone, with every card that nobody removed', async () => {
    let seed = 7
    const random = (n: number) => { seed = (seed * 48271) % 2147483647; return seed % n }
    const all = await two()
    const c = newPhone()
    await cloudConnect(ADDRESS)
    all.push(c)
    const there = new Set(c.rows('SELECT id FROM copy').map((r) => String(r.id)))
    for (let round = 0; round < 40; round++) {
      const p = all[random(3)]
      on(p)
      const known = p.rows('SELECT id, no FROM copy WHERE gone_at IS NULL')
      const its = (await places()).filter((x) => x.kind === 'collection')
      switch (random(5)) {
        case 0: case 1:
          await addCards('collection', its[random(its.length)].id, [card([1, 3, 4][random(3)], { quantity: 1 + random(3) })])
          for (const r of p.rows('SELECT id FROM copy WHERE gone_at IS NULL')) if (!known.some((k) => k.id === r.id)) there.add(String(r.id))
          break
        case 2:
          if (known.length > 3) {
            const one = known[random(known.length)]
            await removeCards('collection', [Number(one.no)])
            there.delete(String(one.id))
          }
          break
        case 3: await makePlace('collection', `Box ${round}`); break
        case 4: if (its.length > 1) await deletePlace('collection', its[0].id, its[1].id)
      }
      if (random(3)) await cloudSync()
    }
    await syncAll(...all, ...all)
    const ids = (p: Phone) => p.rows('SELECT c.id, l.uid FROM copy c JOIN copy_place p ON p.copy_no = c.no JOIN collection l ON l.id = p.collection_id WHERE gone_at IS NULL ORDER BY 1')
    for (const p of all) expect(ids(p)).toEqual(ids(all[0]))
    expect(new Set(ids(c).map((r) => String(r.id)))).toEqual(there)
  }, 60_000)

  const sshd = ['/usr/sbin/sshd', '/usr/bin/sshd'].find(existsSync)
  describe.skipIf(!sshd)('over SSH', () => {
    let server: ChildProcess
    const PORT = 20000 + (process.pid % 20000)
    const start = async (type: string, allowed: string) => {
      const host = join(folder, `host_${type}`)
      if (!existsSync(host)) execFileSync('ssh-keygen', ['-q', '-t', type, '-N', '', '-f', host])
      writeFileSync(join(folder, 'authorized'), allowed, { mode: 0o600 })
      writeFileSync(join(folder, 'sshd'), `Port ${PORT}\nListenAddress 127.0.0.1\nHostKey ${host}\nAuthorizedKeysFile ${join(folder, 'authorized')}\nStrictModes no\nUsePAM no\nPidFile none\n`)
      server = spawn(sshd!, ['-D', '-e', '-f', join(folder, 'sshd')], { stdio: ['ignore', 'ignore', 'pipe'] })
      await new Promise((ready) => server.stderr!.on('data', (d) => { if (String(d).includes('listening')) ready(undefined) }))
      return execFileSync('ssh-keygen', ['-lf', `${host}.pub`], { encoding: 'utf8' }).split(' ')[1]
    }
    afterEach(() => { server.kill() })

    it.each(['ed25519', 'ecdsa', 'rsa'])('asks once whether it is the right server (%s), then trusts only that one', async (type) => {
      const p = newPhone()
      connectGit(p.bridge.git)
      const address = `ssh://${userInfo().username}@127.0.0.1:${PORT}${repo}`
      await expect(cloudConnect(address)).rejects.toThrow("127.0.0.1:" + PORT + " can't be reached.")
      const print = await start(type, '')
      expect(await cloudConnect(address)).toMatchObject({ step: 'trust', fingerprint: print })
      await expect(cloudConnect(address, print)).rejects.toThrow("doesn't know this phone's key")
      expect((await cloud()).state).toBe('off')
      writeFileSync(join(folder, 'authorized'), p.shown)
      expect(await cloudConnect(address, print)).toMatchObject({ step: 'done' })
      await addCards('collection', 1, [card(1)])
      await cloudSync()
      expect(inRepo('cards.jsonl')).toContain('"product":1')
      await expect(cloudConnect(address.replace('cards.git', 'none.git'), print)).rejects.toThrow('There is no repository')
      server.kill()
      await new Promise((r) => server.on('exit', r))
      rmSync(join(folder, `host_${type}`))
      rmSync(join(folder, `host_${type}.pub`))
      await start(type, p.shown)
      await expect(cloudSync()).rejects.toThrow("isn't the server it was before")
    })
  })

  it('does not write its key anywhere but in its own file', () => {
    const p = newPhone()
    expect(p.shown).toMatch(/^ssh-ed25519 [A-Za-z0-9+/]+=* fort-mox$/)
    expect(readFileSync(p.file('key'), 'utf8')).toContain('BEGIN PRIVATE KEY')
  })
})
