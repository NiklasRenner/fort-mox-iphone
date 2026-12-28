import { describe, expect, it } from 'vitest'
import { parseQuery, terms } from '../../phone/cardQuery'
import { searchText, type CardsAsked } from './cards'

const nothing: CardsAsked = {
  mine: true, q: '', reversed: false, colors: '', types: [], rarities: [], finish: 'all', gain: 'all', bought: 'ANY', everyPrinting: false, table: false, limit: 60,
}

describe('The filters as search text', () => {
  it('is empty without filters', () => expect(searchText({ ...nothing, q: '  ' })).toBe(''))
  it('has every filter, in the search language', () => {
    const text = searchText({ ...nothing, colors: 'WB', types: ['Creature', 'Land'], rarities: ['mythic'], minCents: 150, toYear: 2015, q: 'bolt' })
    expect(text).toBe('c:wb (t:creature | t:land) (r:mythic) p:1.5- y:-2015 (bolt')
    expect(terms(parseQuery(text)).map((t) => t.field)).toEqual(['color', 'type', 'type', 'rarity', 'price', 'year', 'name'])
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
