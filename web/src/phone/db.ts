/** The app's database, reached through the shell (Core/catalog/screens.h). SQL in, rows out. */

export type Value = string | number | boolean | null | undefined | readonly (string | number)[] | StepRow
export type Params = Record<string, Value>
/** The number of the row that an earlier step of the same change added. */
export interface StepRow { step: number }
export interface Step { sql: string; params?: Params }
export interface Done { row: number; count: number }

/** How requests reach the database; the app, the tests and the browser on a computer each have their own way. */
export interface Bridge {
  query(request: string): Promise<string>
  change(request: string): Promise<string>
}

let bridge: Bridge | undefined
export const connectDatabase = (b: Bridge) => { bridge = b }

const camel = (column: string) => column.replace(/_([a-z0-9])/g, (_, c: string) => c.toUpperCase())
const clean = (params: Params = {}) =>
  Object.fromEntries(Object.entries(params).map(([k, v]) => [k, v === undefined ? null : v]))

/** Rows as objects, columns in camelCase. A list is passed whole: `IN (SELECT value FROM json_each(:ids))`. */
export async function query<T>(sql: string, params?: Params): Promise<T[]> {
  const answer = JSON.parse(await bridge!.query(JSON.stringify({ sql, params: clean(params) }))) as { columns: string[]; rows: unknown[][] }
  const names = answer.columns.map(camel)
  return answer.rows.map((row) => Object.fromEntries(row.map((v, i) => [names[i], v])) as T)
}

export async function first<T>(sql: string, params?: Params): Promise<T | undefined> {
  return (await query<T>(sql, params))[0]
}

/** All steps or none. The shell remembers the id, so a change that reaches it twice is still done once. */
export async function change(steps: Step[]): Promise<Done[]> {
  if (!steps.length) return []
  const id = Array.from(crypto.getRandomValues(new Uint32Array(4)), (n) => n.toString(36)).join('-')
  return JSON.parse(await bridge!.change(JSON.stringify({ id, steps: steps.map((s) => ({ sql: s.sql, params: clean(s.params) })) })))
}

export const now = () => new Date().toISOString()

/** Today where you are, as yyyy-MM-dd. */
export function today(): string {
  const d = new Date()
  return new Date(d.getTime() - d.getTimezoneOffset() * 60_000).toISOString().slice(0, 10)
}

/** Something the person asked for that can't be done; the message is for them. */
export class Refused extends Error {}
