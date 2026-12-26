/** What the app around the screens does for them (App/Shell.swift), next to answering the database. */
import type { Backup, Status, UpdateState } from '../api/types'
import { first, type Bridge } from './db'

export interface Shell extends Bridge {
  updateState(): Promise<UpdateState>
  /**
   * needed: fetches the prices and cards that are out of date; everything: fetches all of them; links: only matches cards and
   * prices again. Comes back at once, see updateState.
   */
  update(what: 'needed' | 'everything' | 'links'): Promise<void>
  /** Lets you choose price guides you kept, or zips of them, and starts reading those; see updateState. */
  importPrices(): Promise<void>
  /** The scanner, over the whole screen. */
  scan(): Promise<void>
  /** Only in the app: goes to one of its own pages, which stand in for the web ones. */
  open?(path: string): Promise<void>
  /** Asks where to put a copy of your data. */
  saveBackup(): Promise<Backup>
  /** Lets you choose a copy and says what is in it; nothing changes yet. */
  openBackup(): Promise<Backup & { savedAt?: string; decks?: number; orders?: number }>
  /** Puts the copy that openBackup chose in place of your data. */
  restoreBackup(): Promise<void>
  /** Puts a text on the clipboard. */
  copy(text: string): Promise<void>
}

let shell: Shell | undefined
export const connectShell = (s: Shell) => { shell = s }
export const theShell = () => shell!

/** The app has these pages itself (App/Pages); it shows the others over them, with a button to close them. */
export const inApp = () => !!shell?.open
export const isNative = (path: string) => /^\/($|cards$|card\/|market$|scan$|decks$|decks\/\d+$)/.test(path)

/** The iPhone app, when the page runs in it. */
export function iphone(): Shell | undefined {
  const port = (window as { webkit?: { messageHandlers?: { shell?: { postMessage(m: unknown): Promise<unknown> } } } }).webkit?.messageHandlers?.shell
  if (!port) return undefined
  const ask = <T>(what: string, ...values: unknown[]) => port.postMessage([what, ...values]).then(
    (answer) => answer as T,
    (error: unknown) => { throw new Error(error instanceof Error ? error.message : String(error)) })
  const json = async <T>(what: string) => JSON.parse(await ask<string>(what)) as T
  return {
    query: (r) => ask('query', r),
    change: (r) => ask('change', r),
    updateState: () => json('updateState'),
    update: (what) => ask('update', what),
    importPrices: () => ask('importPrices'),
    scan: () => ask('open', '/scan'),
    open: (path) => ask('open', path),
    saveBackup: () => json('saveBackup'),
    openBackup: () => json('openBackup'),
    restoreBackup: () => ask('restoreBackup'),
    copy: (text) => ask('copy', text),
  }
}

export async function status(): Promise<Status> {
  const n = await first<Omit<Status, 'prices'> & { snapshots: number; firstDate: string | null; lastDate: string | null }>(`
      SELECT (SELECT COUNT(*) FROM product) AS products,
             (SELECT CAST(value AS INTEGER) FROM app_state WHERE key = 'cards.count') AS scryfall_cards,
             (SELECT COUNT(*) FROM purchase_order) AS orders, (SELECT COUNT(*) FROM order_line) AS order_lines,
             (SELECT COUNT(*) FROM owned_item o JOIN product p ON p.id_product = o.id_product AND p.is_mtg = 1 AND p.hidden = 0) AS collection_cards,
             (SELECT value FROM app_state WHERE key = 'cards.made') AS cards_made,
             (SELECT value FROM app_state WHERE key = 'tags.made') AS tags_made,
             COUNT(*) AS snapshots,
             (SELECT MIN(guide_date) FROM (SELECT guide_date FROM past_guide UNION ALL SELECT guide_date FROM price_history)) AS first_date, MAX(guide_date) AS last_date FROM price_snapshot`)
  const { snapshots, firstDate, lastDate, ...counts } = n!
  return { ...counts, scryfallCards: counts.scryfallCards ?? 0, prices: { snapshots, first: firstDate, last: lastDate } }
}
