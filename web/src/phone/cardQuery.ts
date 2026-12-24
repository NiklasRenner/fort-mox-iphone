/**
 * The search box's small query language, a subset of Scryfall's: bolt, t:goblin, o:"draw a card", s:mh3, r:m, mv<=2,
 * p:1-10, y:2010-2015, c:rg, i:wub, f:modern, otag:removal, is:owned, deck:kefka, !t:creature, (a | b) ...
 * components/SearchSyntax lists it all. Search runs as you type, so half-typed queries are read kindly: a missing ")" is
 * closed, a stray ")" or a trailing "or" is ignored. The same language as the desktop app's.
 */
import { Refused } from './db'

export type Field = 'name' | 'type' | 'text' | 'set' | 'rarity' | 'manaValue' | 'color' | 'identity' | 'price' | 'year' | 'owned' | 'ownedCard'
  | 'copies' | 'deck' | 'function' | 'legal' | 'banned' | 'restricted' | 'gameChanger'
export type Op = ':' | '=' | '!=' | '<' | '<=' | '>' | '>=' | '..'
/** Values are lower case text, a number, "low..high" (either end may be missing), or colours as WUBRG letters. */
export interface Term { kind: 'term'; field: Field; op: Op; value: string; negated: boolean }
export type Node = Term | { kind: 'all' | 'any'; nodes: Node[] } | { kind: 'not'; node: Node }

const KEYS: Record<string, Field> = {
  n: 'name', t: 'type', o: 'text', oracle: 'text', d: 'text', s: 'set', r: 'rarity', mv: 'manaValue', m: 'manaValue', cmc: 'manaValue',
  c: 'color', i: 'identity', id: 'identity', identity: 'identity', p: 'price', y: 'year', own: 'copies', owned: 'copies',
  otag: 'function', tag: 'function', function: 'function', f: 'legal', format: 'legal', l: 'legal', legal: 'legal', banned: 'banned',
  restricted: 'restricted', deck: 'deck',
}
export const FORMATS = ['standard', 'pioneer', 'modern', 'legacy', 'vintage', 'commander', 'duel', 'pauper']
/** Scryfall's key for Duel Commander. Its "restricted" cards are banned as commander but fine in the deck. */
export const DUEL_COMMANDER = 'duel'
export const COMMANDER_FORMATS = ['commander', DUEL_COMMANDER]
const FORMAT_ALIASES: Record<string, string> = { edh: 'commander', std: 'standard', dc: 'duel', duelcommander: 'duel', 'duel commander': 'duel' }
const RARITIES: Record<string, string> = { c: 'common', u: 'uncommon', r: 'rare', m: 'mythic', s: 'special', b: 'bonus' }
const COLOR_WORDS: Record<string, string> = { white: 'W', blue: 'U', black: 'B', red: 'R', green: 'G' }
export const WUBRG = 'WUBRG'
/** Colour value for "two or more colours". */
export const MULTI = 'M'

/** A format as typed ("EDH", "dc") as its key; not necessarily one of FORMATS. */
export function formatKey(typed: string): string {
  const f = typed.trim().toLowerCase()
  return FORMAT_ALIASES[f] ?? f
}

const everything: Node = { kind: 'all', nodes: [] }
const isEverything = (n: Node) => n.kind === 'all' && n.nodes.length === 0

const TOKEN = /(?<open>!?\()|(?<close>\))|(?<and>&)|(?<or>\|)|(?<neg>!?)(?:(?<key>[A-Za-z]+)(?<op><=|>=|!=|:|=|<|>))?(?<val>"[^"]*"?|[^\s()"&|]+)/g

export function parseQuery(input: string): Node {
  const tokens: (Term | '(' | '!(' | ')' | 'or')[] = []
  for (const m of input.matchAll(TOKEN)) {
    const g = m.groups!
    const word = g.val && !g.neg && !g.key ? g.val.toLowerCase() : ''
    if (g.open) tokens.push(g.open as '(' | '!(')
    else if (g.close) tokens.push(')')
    else if (g.or || word === 'or') tokens.push('or')
    else if (g.and || word === 'and') continue // side by side already means and
    else {
      const t = term(g)
      if (t) tokens.push(t)
    }
  }
  let at = 0
  const either = (): Node => {
    const nodes = [together()]
    while (tokens[at] === 'or') { at++; nodes.push(together()) }
    return { kind: 'any', nodes }
  }
  const together = (): Node => {
    const nodes: Node[] = []
    while (at < tokens.length && tokens[at] !== 'or' && tokens[at] !== ')') {
      const t = tokens[at++]
      if (typeof t === 'object') { nodes.push(t); continue }
      const group = either()
      at++ // the ")"; a missing one is closed at the end
      nodes.push(t === '!(' ? { kind: 'not', node: group } : group)
    }
    return { kind: 'all', nodes }
  }
  let root = either()
  while (at < tokens.length) { // a stray ")": skip it and read on
    at++
    root = { kind: 'all', nodes: [root, either()] }
  }
  return simplify(root)
}

/** Drops empty groups and unwraps groups of one, so "bolt" is just the term. Empty groups match everything. */
function simplify(n: Node): Node {
  if (n.kind === 'term') return n
  if (n.kind === 'not') {
    const inner = simplify(n.node)
    return isEverything(inner) ? inner : { kind: 'not', node: inner }
  }
  const nodes = n.nodes.map(simplify)
    .filter((k) => n.kind === 'all' || !isEverything(k)) // "x or" while typing
    .flatMap((k) => (k.kind === n.kind ? k.nodes : [k]))
  return nodes.length === 1 ? nodes[0] : nodes.length === 0 ? everything : { kind: n.kind, nodes }
}

/** Every term, in the order typed. */
export function terms(n: Node): Term[] {
  if (n.kind === 'term') return [n]
  return n.kind === 'not' ? terms(n.node) : n.nodes.flatMap(terms)
}

/** The values of the terms that must match: not under a negation or an "or". */
export function required(n: Node, field: Field): string[] {
  if (n.kind === 'term') return !n.negated && n.field === field ? [n.value] : []
  return n.kind === 'all' ? n.nodes.flatMap((k) => required(k, field)) : []
}

/** One term, or undefined when the token says nothing (a lone "!", empty quotes, o:a). */
function term(g: Record<string, string>): Term | undefined {
  const negated = !!g.neg
  const quoted = g.val.startsWith('"')
  const value = quoted ? g.val.slice(1).replace(/"$/, '') : g.val
  const lower = value.toLowerCase()
  const make = (field: Field, op: Op, v: string): Term => ({ kind: 'term', field, op, value: v, negated })
  if (!g.key) return value.trim() && value !== '!' ? make('name', ':', lower) : undefined

  const typed = g.key + g.op
  const key = g.key.toLowerCase()
  const op = g.op as Op
  const plain = op === ':' || op === '='
  if (!value.trim()) throw new Refused(`"${typed}" needs a value`)
  const wrongOp = () => new Refused(`"${typed}" isn't supported. Use ${g.key}:`)
  if (key === 'is') {
    if (!plain) throw wrongOp()
    const v = lower.replace(/[-_]/g, '')
    if (['owned', 'own', 'collection'].includes(v)) return make('owned', '=', 'y')
    if (['ownedcard', 'owncard'].includes(v)) return make('ownedCard', '=', 'y')
    if (['gamechanger', 'gc'].includes(v)) return make('gameChanger', '=', 'y')
    throw new Refused(`is: knows is:owned, is:ownedcard and is:gamechanger (or is:gc), not "is:${value}"`)
  }
  const field = KEYS[key]
  if (!field) throw new Refused(`Unknown filter "${typed}". Use n: t: o: s: r: mv: c: i: p: y: own: otag: f: banned: restricted: deck: or is:`)
  // o:y / o:n / o:a meant owned before o: became rules text (as on Scryfall); old links keep working
  if (key === 'o' && plain && !quoted) {
    if (lower === 'y' || lower === 'n') return make('owned', '=', lower)
    if (lower === 'a') return undefined
  }
  switch (field) {
    case 'manaValue': case 'price': case 'year': case 'copies': return { ...numeric(field, g.key, op, value), negated }
    case 'color': {
      const colors = colorLetters(value)
      if (['!=', '<', '>'].includes(op) || (colors === MULTI && op !== ':')) throw wrongOp()
      return make(field, op === ':' ? '>=' : op, colors) // c: means "includes", like Scryfall
    }
    case 'identity': {
      const colors = colorLetters(value)
      if (['!=', '<', '>'].includes(op) || colors === MULTI) throw wrongOp()
      return make(field, op === ':' ? '<=' : op, colors) // i: means "fits in this deck", Commander's rule
    }
  }
  if (!plain) throw wrongOp()
  switch (field) {
    case 'set': return make(field, op, lower.trim())
    case 'deck': return make(field, '=', lower.trim())
    // otag:"card advantage" and otag:card_advantage mean otag:card-advantage
    case 'function': return make(field, '=', lower.trim().replace(/[\s_]+/g, '-'))
    case 'rarity': {
      const rarity = RARITIES[lower] ?? (Object.values(RARITIES).includes(lower) ? lower : undefined)
      if (!rarity) throw new Refused(`Unknown rarity "${value}". Use common, uncommon, rare, mythic, special or bonus`)
      return make(field, '=', rarity)
    }
    case 'legal': case 'banned': case 'restricted': {
      const f = formatKey(value)
      if (!FORMATS.includes(f)) {
        throw new Refused(`Unknown format "${value}". Use ${FORMATS.join(', ')}${key === 'f' ? `. For what a card does, use otag:${value}` : ''}`)
      }
      return make(field, '=', f)
    }
    default: return make(field, ':', lower)
  }
}

const RANGE = /^(\d+(?:[.,]\d+)?)?-(\d+(?:[.,]\d+)?)?$/

/** With ":" or "=" the value may be a range "a-b" with either end left out. A price is always a range. */
function numeric(field: Field, key: string, op: Op, value: string): Term {
  const make = (o: Op, v: string): Term => ({ kind: 'term', field, op: o, value: v, negated: false })
  const plain = op === ':' || op === '='
  const range = plain && RANGE.exec(value)
  if (range) {
    if (range[1] === undefined && range[2] === undefined) {
      throw new Refused(`A range needs at least one end, like ${key}:1-5, ${key}:-5 or ${key}:5-`)
    }
    return make('..', [range[1], range[2]].map((end) => (end === undefined ? '' : number(field, end))).join('..'))
  }
  if (field === 'price' && plain) throw new Refused('Price is a range in euro, like p:1-10, p:-1 (up to 1) or p:50- (50 and up)')
  const n = number(field, value)
  if (field === 'year' && plain) return make('..', `${n}..${n}`)
  return make(op === ':' ? '=' : op, n)
}

function number(field: Field, typed: string): string {
  const n = /^\d*[.,]?\d+$|^\d+[.,]$/.test(typed) ? Number(typed.replace(',', '.')) : NaN
  const whole = field === 'year' || field === 'copies'
  if (Number.isNaN(n) || (whole && !Number.isInteger(n))) {
    const what = field === 'price' ? 'Price must be euro, like p:1-10 or p<0.5'
      : field === 'year' ? 'Year must be a year, like y:2020 or y:2010-2015'
      : field === 'copies' ? 'Copies must be a whole number, like own:2 or own>=1'
      : 'Mana value must be a number, like mv:3, mv:2-4 or mv<=2'
    throw new Refused(`${what} (got "${typed}")`)
  }
  return String(n)
}

/** WUBRG letters in that order; "" for colourless, MULTI for multicoloured. */
function colorLetters(typed: string): string {
  const s = typed.toLowerCase().trim()
  if (['c', 'colorless', 'colourless'].includes(s)) return ''
  if (['m', 'multi', 'multicolor', 'multicolour'].includes(s)) return MULTI
  if (COLOR_WORDS[s]) return COLOR_WORDS[s]
  if (!/^[wubrg]+$/.test(s)) {
    throw new Refused(`Unknown colour "${typed}". Use letters w u b r g (e.g. c:rg), a colour name, c for colourless or m for multicoloured`)
  }
  return [...WUBRG].filter((c) => s.includes(c.toLowerCase())).join('')
}
