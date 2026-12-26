/** Where App/Rules.swift comes in. The app runs this in a bare JavaScript engine: no window, no crypto, no timers. */
import { connectDatabase } from '../phone/db'
import { rules } from './rules'

type Answered = (text: string) => void
/** What the app gives us. */
declare const phone: { query(request: string, done: Answered, failed: Answered): void; change(request: string, done: Answered, failed: Answered): void; random(): number }

globalThis.crypto ??= { getRandomValues: (list: Uint32Array) => list.map(() => phone.random()) } as unknown as Crypto

const promised = (ask: (request: string, done: Answered, failed: Answered) => void) => (request: string) =>
  new Promise<string>((done, failed) => { ask(request, done, (why) => { failed(new Error(why)) }) })
connectDatabase({ query: promised(phone.query), change: promised(phone.change) })

/** `values` is a JSON list; null stands for "not given" where a value may be left out. */
Object.assign(globalThis, {
  ask: (what: keyof typeof rules, values: string, done: Answered, failed: Answered) => {
    const given = (JSON.parse(values) as unknown[]).map((v) => v ?? undefined)
    const work = rules[what] as (...values: unknown[]) => Promise<unknown>
    work(...given).then((answer) => { done(JSON.stringify(answer ?? null)) }, (e: unknown) => { failed(e instanceof Error ? e.message : String(e)) })
  },
})
