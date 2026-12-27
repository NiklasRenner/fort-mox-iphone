/** The scanner's sheet, and adding what is on it. */
import type { Finish, ScanCard, ScanToAdd } from '../../api/types'
import { frontName } from '../../lib/deck'
import { finishesToPick } from '../../lib/finish'
import { decide, defaultChoice, defaultRepeatChoice, findRepeats, repeatsToRemove, splitReady } from '../../lib/scanImport'
import { copyValue } from '../../lib/value'
import * as catalog from '../../phone/catalog'
import { query } from '../../phone/db'
import * as scans from '../../phone/scans'

export interface ScannedCard {
  id: number
  /** The photo's name. */
  uuid: string
  /** Still being recognised. */
  reading: boolean
  name: string | null
  printingId: string | null
  /** "HOC 32" */
  printing: string | null
  image: string | null
  finish: Finish | null
  finishes: Finish[]
  valueCents: number | null
  /** Why it can't be added yet. */
  problem: string | null
  /** The printings it could be, when the scanner couldn't tell. */
  versions: ScanCard[]
}

export interface Scanned {
  /** Newest first. */
  cards: ScannedCard[]
  valueCents: number
  /** How many can be added now. */
  ready: number
}

export async function scanned(): Promise<Scanned> {
  const [known, reading] = await Promise.all([scans.scansToAdd(), query<{ id: number; uuid: string }>("SELECT id, uuid FROM scan WHERE state = 'new'")])
  const prices = await catalog.summaries(known.flatMap((e) => e.idProduct ?? []))
  const card = (e: ScanToAdd): ScannedCard => {
    const price = e.idProduct === null ? undefined : prices.get(e.idProduct)
    return {
      id: e.photo.id, uuid: e.photo.uuid, reading: false, name: e.photo.name && frontName(e.photo.name),
      printingId: e.photo.printingId, printing: e.photo.setCode && `${e.photo.setCode.toUpperCase()} ${e.photo.collectorNumber}`, image: e.photo.imageNormal, finish: e.finish,
      finishes: e.photo.printingId ? finishesToPick(e.photo.finishes) : [], valueCents: price ? copyValue(price, e.foil) : null, problem: e.problem,
      versions: e.versions.length > 1 ? e.versions : [],
    }
  }
  const all = [...known.map(card), ...reading.map(({ id, uuid }): ScannedCard => ({
    id, uuid, reading: true, name: null, printingId: null, printing: null, image: null, finish: null, finishes: [], valueCents: null, problem: null, versions: [],
  }))].sort((a, b) => b.id - a.id)
  return { cards: all, valueCents: all.reduce((sum, c) => sum + (c.valueCents ?? 0), 0), ready: known.filter((e) => !e.problem).length }
}

/** What happens to each scan, for Rules.acceptScans. */
export interface ScanPlan { add: number[]; skip: number[]; remove: number[] }

/**
 * Without a yes, a card that was scanned twice in a row counts once, and one you already have isn't added again unless
 * more copies were scanned than you have.
 */
export async function scanPlan(chosen: number[], repeatsToo: boolean, ownedToo: boolean): Promise<ScanPlan> {
  const list = (await scans.scansToAdd()).filter((e) => chosen.includes(e.photo.id))
  const remove = repeatsToo ? [] : repeatsToRemove(findRepeats(list), defaultRepeatChoice)
  const { fresh, duplicates } = splitReady(list.filter((e) => !remove.includes(e.photo.id)))
  return { ...decide(fresh, duplicates, ownedToo ? () => 'all' : defaultChoice), remove }
}
