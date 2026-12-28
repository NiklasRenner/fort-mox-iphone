import { describe, expect, it } from 'vitest'
import { parseQuery, terms } from '../../phone/cardQuery'
import { searchText, type CardsAsked } from './cards'

const nothing: CardsAsked = {
  mine: true, q: '', reversed: false, colors: '', colorWay: 'has', types: [], rarities: [], sets: [], tags: [], finish: 'all', gain: 'all', bought: 'ANY', everyPrinting: false, table: false, limit: 60,
}

describe('The filters as search text', () => {
  it('is empty without filters', () => expect(searchText({ ...nothing, q: '  ' })).toBe(''))
  it('has every filter, in the search language', () => {
    const text = searchText({ ...nothing, colors: 'WB', types: ['Creature', 'Land'], rarities: ['mythic'], minCents: 150, toYear: 2015, q: 'bolt' })
    expect(text).toBe('c:wb (t:creature | t:land) (r:mythic) p:1.5- y:-2015 (bolt')
    expect(terms(parseQuery(text)).map((t) => t.field)).toEqual(['color', 'type', 'type', 'rarity', 'price', 'year', 'name'])
  })
  it('says what a card has to do with the colours', () => {
    expect((['has', 'only', 'fits'] as const).map((colorWay) => searchText({ ...nothing, colors: 'WB', colorWay }))).toEqual(['c:wb', 'c=wb', 'i:wb'])
    expect(searchText({ ...nothing, colors: 'C', colorWay: 'fits' })).toBe('c:c')
  })
  it('has mana value, sets, tags and a format', () => {
    const text = searchText({ ...nothing, fromMana: 2, toMana: 4, sets: [{ code: 'mh3', name: '', year: '' }, { code: 'bro', name: '', year: '' }], tags: [{ value: 'mana-rock', name: '' }, { value: 'draw', name: '' }], legal: 'modern' })
    expect(text).toBe('mv:2-4 (s:mh3 | s:bro) otag:mana-rock otag:draw f:modern')
    expect(terms(parseQuery(text)).map((t) => t.field)).toEqual(['manaValue', 'set', 'set', 'function', 'function', 'legal'])
    expect(searchText({ ...nothing, fromMana: 7 })).toBe('mv:7-')
  })
  it('means no lands by mana value 0, unless it says lands', () => {
    expect(searchText({ ...nothing, fromMana: 0, toMana: 1 })).toBe('mv:0-1 !t:land')
    expect(searchText({ ...nothing, fromMana: 0, toMana: 0, types: ['Land'] })).toBe('(t:land) mv:0-0')
  })
  it('takes tag: and otag: for the same', () => {
    expect(parseQuery('tag:"card advantage" !tag:ramp')).toEqual(parseQuery('otag:card-advantage !otag:ramp'))
  })

  it('keeps the filters whatever is typed', () => {
    for (const q of ['goblin or elf', 'o:"draw a', '(t:elf', 'elf)']) {
      const root = parseQuery(searchText({ ...nothing, rarities: ['rare'], q }))
      expect(root.kind, q).toBe('all')
      expect(root, q).toMatchObject({ nodes: [{ field: 'rarity', value: 'rare' }, {}] })
    }
  })
})
