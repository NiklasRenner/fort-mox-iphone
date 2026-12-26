/**
 * Writes the Swift side of src/native/rules.ts: a type for every type it mentions and a function for every rule, so that
 * native pages and the rules can't drift apart. `misfit` checks a real answer against the same types.
 */
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { parseSync } from 'vite'

export type Type =
  | { kind: 'int' | 'fraction' | 'bool' | 'string' | 'nothing' }
  | { kind: 'list' | 'map' | 'maybe'; of: Type }
  | { kind: 'named'; name: string }
interface Field { name: string; type: Type; doc: string[] }
export interface Struct { kind: 'struct'; name: string; doc: string[]; fields: Field[]; inside: Declared[] }
export interface Choice { kind: 'choice'; name: string; doc: string[]; values: string[] }
type Declared = Struct | Choice
interface Asked { name: string; type: Type; mayBeLeftOut: boolean }
interface Rule { name: string; doc: string[]; asks: Asked[]; answer: Type }
export interface Model { types: Map<string, Declared>; rules: Rule[] }

// the parser's tree
type Tree = any // eslint-disable-line
interface File { path: string; exported: Map<string, { node: Tree; start: number }>; imported: Map<string, string>; doc(start: number): string[] }

const PLAIN: Record<string, Type['kind']> = { TSNumberKeyword: 'int', TSBooleanKeyword: 'bool', TSStringKeyword: 'string', TSVoidKeyword: 'nothing' }
const capital = (s: string) => s[0].toUpperCase() + s.slice(1)

export function readRules(path: string): Model {
  const files = new Map<string, File>()
  const model: Model = { types: new Map(), rules: [] }
  const from = new Map<string, string>()

  function open(path: string): File {
    const known = files.get(path)
    if (known) return known
    const text = readFileSync(path, 'utf8')
    const { program, comments, errors } = parseSync(path, text) as Tree
    if (errors.length) throw new Error(`${path}: ${errors[0].message}`)
    const file: File = {
      path, exported: new Map(), imported: new Map(),
      doc(start) {
        const c = comments.findLast((c: Tree) => c.end <= start)
        if (!c || !c.value.startsWith('*') || text.slice(c.end, start).trim()) return []
        return c.value.slice(1).split('\n').map((line: string) => line.replace(/^\s*\*?/, '').trim()).filter(Boolean)
      },
    }
    for (const n of program.body) {
      if (n.type === 'ImportDeclaration') for (const s of n.specifiers) if (s.imported) file.imported.set(s.local.name, n.source.value)
      const d = n.type === 'ExportNamedDeclaration' ? n.declaration : n
      if (d?.type === 'TSInterfaceDeclaration' || d?.type === 'TSTypeAliasDeclaration') file.exported.set(d.id.name, { node: d, start: n.start })
    }
    files.set(path, file)
    return file
  }

  /** Makes sure the type is in the model; Swift has one space for names, so two different types can't share one. */
  function named(file: File, name: string): Type {
    if (name === 'Fraction') return { kind: 'fraction' }
    const found = file.exported.get(name)
    if (!found) {
      const source = file.imported.get(name)
      if (!source) throw new Error(`${file.path}: ${name} is not a type that Swift can have`)
      return named(open(join(dirname(file.path), `${source.replace(/\.ts$/, '')}.ts`)), name)
    }
    if (from.has(name) && from.get(name) !== file.path) throw new Error(`two types are called ${name}: in ${from.get(name)} and ${file.path}`)
    if (!from.has(name)) {
      from.set(name, file.path)
      const { node, start } = found
      const body = node.type === 'TSInterfaceDeclaration' ? node.body.body : node.typeAnnotation
      if (node.extends?.length) throw new Error(`${name}: write its fields out, "extends" isn't supported`)
      model.types.set(name, declare(file, name, file.doc(start), body))
    }
    return { kind: 'named', name }
  }

  function declare(file: File, name: string, doc: string[], body: Tree): Declared {
    const values = literals(body)
    if (values) return { kind: 'choice', name, doc, values }
    const members: Tree[] | undefined = Array.isArray(body) ? body : body.members
    if (!members) throw new Error(`${file.path}: ${name} is neither fields nor a choice of texts`)
    const inside: Declared[] = []
    const fields = members.map((m): Field => {
      if (m.type !== 'TSPropertySignature') throw new Error(`${name}: only plain fields`)
      return { name: m.key.name, type: optional(m.optional, type(file, m.typeAnnotation.typeAnnotation, m.key.name, inside)), doc: file.doc(m.start) }
    })
    return { kind: 'struct', name, doc, fields, inside }
  }

  const literals = (n: Tree): string[] | undefined => {
    const all = n.type === 'TSUnionType' ? n.types : [n]
    return all.length > 0 && all.every((t: Tree) => t.type === 'TSLiteralType' && typeof t.literal.value === 'string') ? all.map((t: Tree) => t.literal.value) : undefined
  }
  const optional = (is: boolean, of: Type): Type => (is && of.kind !== 'maybe' ? { kind: 'maybe', of } : of)

  /** `inside` takes types that are written out in the middle of another one; they are named after their field. */
  function type(file: File, n: Tree, field: string, inside?: Declared[]): Type {
    if (PLAIN[n.type]) return { kind: PLAIN[n.type] } as Type
    if (n.type === 'TSParenthesizedType') return type(file, n.typeAnnotation, field, inside)
    if (n.type === 'TSArrayType') return { kind: 'list', of: type(file, n.elementType, field, inside) }
    if (n.type === 'TSUnionType' && n.types.some((t: Tree) => t.type === 'TSNullKeyword')) {
      const rest = n.types.filter((t: Tree) => t.type !== 'TSNullKeyword')
      return optional(true, type(file, rest.length === 1 ? rest[0] : { type: 'TSUnionType', types: rest }, field, inside))
    }
    if (n.type === 'TSTypeReference') {
      const name = n.typeName.name, given = n.typeArguments?.params
      if (name === 'Record' && given[0].type === 'TSStringKeyword') return { kind: 'map', of: type(file, given[1], field, inside) }
      if (!given) return named(file, name)
    }
    if (inside && (n.type === 'TSTypeLiteral' || literals(n))) {
      const own = declare(file, capital(field), [], n)
      inside.push(own)
      return { kind: 'named', name: own.name }
    }
    throw new Error(`${file.path}: "${field}" has a type that Swift can't have (${n.type}); give it a name or make it plainer`)
  }

  const file = open(path)
  for (const m of file.exported.get('Rules')!.node.body.body) {
    const answer = m.returnType.typeAnnotation
    if (m.type !== 'TSMethodSignature' || answer.typeName?.name !== 'Promise') throw new Error(`${m.key.name}: a rule is a function that answers a Promise`)
    model.rules.push({
      name: m.key.name, doc: file.doc(m.start), answer: type(file, answer.typeArguments.params[0], m.key.name),
      asks: m.params.map((p: Tree): Asked => ({ name: p.name, mayBeLeftOut: p.optional, type: optional(p.optional, type(file, p.typeAnnotation.typeAnnotation, p.name)) })),
    })
  }
  return model
}

// ----- Swift -----

const KEYWORDS = new Set(['case', 'class', 'default', 'extension', 'for', 'func', 'import', 'in', 'is', 'let', 'operator', 'private', 'public', 'repeat', 'return', 'self', 'static', 'switch', 'var', 'where'])
const word = (s: string) => (KEYWORDS.has(s) ? `\`${s}\`` : s)
const NAMES = { int: 'Int', fraction: 'Double', bool: 'Bool', string: 'String', nothing: 'Void' }

function swiftType(t: Type): string {
  switch (t.kind) {
    case 'list': return `[${swiftType(t.of)}]`
    case 'map': return `[String: ${swiftType(t.of)}]`
    case 'maybe': return `${swiftType(t.of)}?`
    case 'named': return t.name
    default: return NAMES[t.kind]
  }
}

/** PRICE_DESC -> priceDesc */
const caseName = (value: string) => word(value === value.toUpperCase() ? value.toLowerCase().replace(/_(.)/g, (_, c: string) => c.toUpperCase()) : value)

function swiftDeclared(d: Declared): string[] {
  const doc = d.doc.map((l) => `/// ${l}`)
  if (d.kind === 'choice') {
    return [...doc, `enum ${d.name}: String, Codable, Hashable, Sendable, CaseIterable {`,
      ...d.values.map((v) => { const name = caseName(v); return `    case ${name}${name === v ? '' : ` = ${JSON.stringify(v)}`}` }), '}']
  }
  const id = d.fields.find((f) => f.name === 'id' && f.type.kind !== 'maybe')
  return [...doc, `struct ${d.name}: Codable, Hashable, Sendable${id ? ', Identifiable' : ''} {`,
    ...d.inside.flatMap(swiftDeclared).map((l) => `    ${l}`),
    ...d.fields.flatMap((f) => [...f.doc.map((l) => `    /// ${l}`), `    var ${word(f.name)}: ${swiftType(f.type)}`]), '}']
}

function swiftRule(r: Rule): string[] {
  const asks = r.asks.map((a, i) => `${i ? '' : '_ '}${word(a.name)}: ${swiftType(a.type)}${a.mayBeLeftOut ? ' = nil' : ''}`)
  const call = `try await ask(${[JSON.stringify(r.name), ...r.asks.map((a) => word(a.name))].join(', ')})`
  return [...r.doc.map((l) => `    /// ${l}`),
    r.answer.kind === 'nothing' ? `    func ${word(r.name)}(${asks.join(', ')}) async throws { let _: Nothing? = ${call} }`
      : `    func ${word(r.name)}(${asks.join(', ')}) async throws -> ${swiftType(r.answer)} { ${call} }`]
}

export function toSwift({ types, rules }: Model): string {
  return ['// Made from web/src/native/rules.ts by web/native/swift.ts; change it there.', '',
    ...[...types.values()].flatMap((d) => [...swiftDeclared(d), '']),
    'extension Rules {', ...rules.flatMap(swiftRule), '}', ''].join('\n')
}

// ----- checking answers -----

/** Where an answer isn't what its type says, as Swift would refuse it; undefined when it fits. */
export function misfit({ types }: Model, answer: Type, value: unknown): string | undefined {
  function check(t: Type, v: unknown, path: string, inside: Declared[]): string | undefined {
    const wrong = `${path} should be ${swiftType(t)}, not ${JSON.stringify(v)?.slice(0, 80)}`
    const firstOf = (values: [string | number, unknown][], of: Type) => {
      for (const [k, x] of values) {
        const found = check(of, x, `${path}.${k}`, inside)
        if (found) return found
      }
    }
    switch (t.kind) {
      case 'nothing': return undefined
      case 'maybe': return v === null || v === undefined ? undefined : check(t.of, v, path, inside)
      case 'int': return Number.isSafeInteger(v) ? undefined : wrong
      case 'fraction': return Number.isFinite(v) ? undefined : wrong
      case 'bool': return typeof v === 'boolean' ? undefined : wrong
      case 'string': return typeof v === 'string' ? undefined : wrong
      case 'list': return Array.isArray(v) ? firstOf([...v.entries()], t.of) : wrong
      case 'map': return v && typeof v === 'object' ? firstOf(Object.entries(v), t.of) : wrong
      case 'named': {
        const d = inside.find((x) => x.name === t.name) ?? types.get(t.name)!
        if (d.kind === 'choice') return d.values.includes(v as string) ? undefined : `${wrong} (${d.values.join(', ')})`
        if (!v || typeof v !== 'object') return wrong
        for (const f of d.fields) {
          const found = check(f.type, (v as Record<string, unknown>)[f.name], `${path}.${f.name}`, d.inside)
          if (found) return found
        }
      }
    }
  }
  return check(answer, value, 'answer', [])
}
