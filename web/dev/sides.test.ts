import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { existsSync } from 'node:fs'
import { cardView } from '../src/native/pages/card'
import { connectDatabase } from '../src/phone/db'
import { makePhone, program } from './phone'

describe.skipIf(!existsSync(program))('What a card page says', () => {
  let p: ReturnType<typeof makePhone>
  let bridge: ReturnType<typeof p.start>
  beforeAll(() => {
    const card = { oracle: 'o', set: 'tst', number: '1' }
    p = makePhone([
      { ...card, id: 'ring', name: 'Sol Ring', text: 'Add two.' },
      { ...card, id: 'valki', name: 'Valki // Tibalt', layout: 'modal_dfc', back: 'https://back', faces: [
        { name: 'Valki', mana_cost: '{1}{B}', type_line: 'Creature — God', stats: '2/1', oracle_text: 'Reveal.' },
        { name: 'Tibalt', mana_cost: '{5}{B}{R}', type_line: 'Planeswalker — Tibalt', stats: '5', oracle_text: 'Exile.' }] },
      { ...card, id: 'fire', name: 'Fire // Ice', layout: 'split', faces: [{ name: 'Fire', mana_cost: '{1}{R}', type_line: 'Instant' }, { name: 'Ice', mana_cost: '{1}{U}', type_line: 'Instant' }] },
      { ...card, id: 'giant', name: 'Giant // Stomp', layout: 'adventure', faces: [
        { name: 'Giant', mana_cost: '{2}{R}', type_line: 'Creature — Giant', stats: '4/3', flavor_text: 'Big.' }, { name: 'Stomp', mana_cost: '{1}{R}', type_line: 'Instant — Adventure' }] },
      { ...card, id: 'art', name: 'Exhume // Exhume', type: 'Card // Card', layout: 'art_series', back: 'https://back' },
    ], [{ id: 5, printing: 'art' }, { id: 1, printing: 'ring' }, { id: 2, printing: 'valki' }, { id: 3, printing: 'fire' }, { id: 4, printing: 'giant' }])
    connectDatabase(bridge = p.start())
  })
  afterAll(() => {
    bridge.stop()
    p.remove()
  })
  const sides = async (id: number) => (await cardView(id)).sides

  it('is one thing for an ordinary card', async () => {
    expect(await sides(1)).toEqual([{ title: 'Sol Ring', printedAs: null, parts: [{ heading: null, manaCost: null, type: 'Artifact', stats: null, text: 'Add two.', flavor: null }] }])
  })
  it('has a name once that is on both sides', async () => {
    expect(await sides(5)).toMatchObject([{ title: 'Exhume', parts: [{ heading: null, type: 'Card' }] }])
  })
  it('is what each side says when the back is a card too', async () => {
    expect(await sides(2)).toMatchObject([
      { title: 'Valki', parts: [{ heading: null, manaCost: '{1}{B}', stats: '2/1', text: 'Reveal.' }] },
      { title: 'Tibalt', parts: [{ heading: null, manaCost: '{5}{B}{R}', stats: 'Loyalty 5', text: 'Exile.' }] },
    ])
  })
  it('has both halves of a split card under its whole name', async () => {
    expect(await sides(3)).toMatchObject([{ title: 'Fire // Ice', parts: [{ heading: 'Fire', manaCost: '{1}{R}' }, { heading: 'Ice', manaCost: '{1}{U}' }] }])
  })
  it('has the spell of an adventure after its creature', async () => {
    expect(await sides(4)).toMatchObject([{ title: 'Giant', parts: [{ heading: null, stats: '4/3', flavor: 'Big.' }, { heading: 'Stomp', manaCost: '{1}{R}', stats: null }] }])
  })
})
