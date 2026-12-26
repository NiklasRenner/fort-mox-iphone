import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, truncateSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { gzipSync } from 'node:zlib'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { addItem, valueHistory } from '../src/phone/collection'
import { connectDatabase, query } from '../src/phone/db'
import { history } from '../src/phone/prices'
import { makePhone, program } from './phone'

const reader = join(program, '../build_catalog'), sql = join(import.meta.dirname, '../../Core/catalog/sql')
const guide = (day: string, trends: Record<number, number>) => JSON.stringify({
  version: 1, createdAt: `${day}T02:44:58+0200`,
  priceGuides: Object.entries(trends).map(([id, trend]) => ({ idProduct: Number(id), low: trend, trend, 'avg-foil': null })),
})

describe.skipIf(!existsSync(reader))('Price guides you kept', () => {
  let p: ReturnType<typeof makePhone>
  let bridge: ReturnType<typeof p.start> | undefined
  beforeEach(() => {
    p = makePhone([{ id: 'ring', oracle: 'o-ring', name: 'Sol Ring', set: 'cmm', number: '410' }, { id: 'gix', oracle: 'o-gix', name: 'Gix', set: 'bro', number: '95' }],
      [{ id: 1, printing: 'ring' }, { id: 2, printing: 'gix' }])
  })
  afterEach(() => {
    bridge?.stop()
    bridge = undefined
    p.remove()
  })
  const write = (name: string, contents: string | Buffer) => {
    writeFileSync(p.file(name), contents)
    return p.file(name)
  }
  const read = (...files: string[]) =>
    execFileSync(reader, [p.file('catalog.db'), p.file('mine.db'), sql, ...files.map((f) => `past=${f}`)], { encoding: 'utf8' }).split('\n').filter((l) => /added|not read:/.test(l))
      .map((l) => l.replace(/, [\d.e-]+ s$/, '').trim())
  const open = () => connectDatabase(bridge = p.start())
  const known = async (id: number) => (await history(id)).filter((h) => !h.estimated).map((h) => [h.date, h.trend])

  it('reads them plain, gzipped and from a zip, each day once', () => {
    const files = [write('a.json', guide('2026-12-20', { 1: 1 })), write('b.json.gz', gzipSync(guide('2026-08-03', { 1: 2 }))), write('same day.json', guide('2026-08-03', { 1: 3 }))]
    const other = [write('c.json', guide('2026-08-04', { 1: 4 })), write('orders.csv', 'OrderID;'), files[1]]
    execFileSync('python3', ['-m', 'zipfile', '-c', p.file('all.zip'), ...other])
    expect(read(...files, p.file('all.zip'))).toEqual(['3 days added (2026-08-03 to 2026-12-20), 2 files known, 1 not read', 'not read: orders.csv'])
    expect(read(...files, p.file('all.zip'))[0]).toContain('0 days added')
  })

  it('leaves nothing behind of a damaged one, and reads the rest', () => {
    const cut = write('cut.json', guide('2026-08-03', { 1: 2, 2: 3 })), zip = p.file('cut.zip'), good = write('good.json', guide('2026-08-04', { 1: 4 }))
    truncateSync(cut, readFileSync(cut).length - 20)
    execFileSync('python3', ['-m', 'zipfile', '-c', zip, good])
    truncateSync(zip, readFileSync(zip).length - 30)
    expect(read(write('now.json', guide('2026-12-20', { 1: 1 })), cut, zip, good))
      .toEqual(['2 days added (2026-08-04 to 2026-12-20), 0 files known, 2 not read', 'not read: cut.zip', 'not read: cut.json'])
  })

  it('keeps every day of your cards and one a week of the others', async () => {
    open()
    await addItem({ idProduct: 1, quantity: 1, foil: false })
    bridge!.stop()
    const old = ['2026-08-04', '2026-08-05', '2026-08-06', '2026-08-14']
    read(write('now.json', guide('2026-12-20', { 1: 5, 2: 5 })), ...old.map((day, i) => write(`${i}.json`, guide(day, { 1: i + 1, 2: i + 1 }))))
    open()
    expect(await known(1)).toEqual([...old.map((day, i) => [day, (i + 1) * 100]), ['2026-12-20', 500]])
    expect(await known(2)).toEqual([['2026-08-04', 100], ['2026-08-14', 400], ['2026-12-20', 500]])
  })

  it('draws no dips where only some of your cards have a price', async () => {
    open()
    await addItem({ idProduct: 1, quantity: 1, foil: false })
    bridge!.stop()
    const days = ['2026-08-03', '2026-08-04', '2026-08-05'].map((day) => write(`${day}.json`, guide(day, { 1: 1, 2: 2 })))
    read(write('now.json', guide('2026-12-20', { 1: 1, 2: 2 })), ...days)
    open()
    await addItem({ idProduct: 2, quantity: 1, foil: false })
    expect(new Set((await valueHistory()).map((v) => v.valueCents))).toEqual(new Set([300]))
    expect((await query('SELECT * FROM past_guide')).length).toBe(4)
  })
})
