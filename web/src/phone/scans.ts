/** Scanned cards that wait to be added to the collection. The scanner writes them (App/ScanStore.swift); the rest is here. */
import type { ScanCard, ScanDeckTarget, ScanFinish, ScanImportOutcome, ScanSession, ScanToAdd } from '../api/types'
import { addStep } from './collection'
import { Refused, change, first, now, query, type Step } from './db'
import { addCardStep, createStep, touch } from './decks'
import { anyNumber, byIds, canBeCommander, listingKey, listings, type Printing } from './printings'

interface Row {
  id: number; uuid: string; sessionId: number | null; takenAt: string; printingId: string | null; finish: ScanFinish | null; versionOptions: string | null
}

/** A finish nobody chose: normal when the card comes in it, else its only finish. */
function defaultFinish(p: Printing): ScanFinish {
  const known = p.finishes?.split(',') ?? []
  return known.includes('nonfoil') || !known.length ? 'nonfoil' : known.includes('foil') ? 'foil' : 'etched'
}

const cardOf = (p: Printing): ScanCard => ({
  id: p.id, oracleId: p.oracleId, name: p.name, setCode: p.setCode, setName: p.setName, collectorNumber: p.collectorNumber,
  imageNormal: p.imageNormal, finishes: p.finishes,
})

export async function scansToAdd(): Promise<ScanToAdd[]> {
  const rows = await query<Row>("SELECT * FROM scan WHERE state = 'pending' ORDER BY id")
  const options = (r: Row) => r.versionOptions?.split(',') ?? []
  const cards = await byIds(rows.flatMap((r) => [...(r.printingId ? [r.printingId] : []), ...options(r)]))
  const known = rows.map((r) => {
    const card = r.printingId ? cards.get(r.printingId) : undefined
    return { r, card, finish: card ? r.finish ?? defaultFinish(card) : null }
  })
  const sold = await listings(known.flatMap(({ card, finish }) => (card && finish ? [{ printingId: card.id, finish }] : [])))
  const owned = new Map((await query<{ printing: string; foil: number; copies: number }>(`
    SELECT COALESCE(p.printing_id, p.scryfall_id) AS printing, o.foil, COUNT(*) AS copies
    FROM owned_item o JOIN product p ON p.id_product = o.id_product
    WHERE COALESCE(p.printing_id, p.scryfall_id) IN (SELECT value FROM json_each(:ids)) GROUP BY 1, 2`, { ids: [...cards.keys()] }))
    .map((o) => [`${o.printing} ${o.foil}`, o.copies]))
  return known.map(({ r, card, finish }) => {
    const idProduct = card && finish ? sold.get(listingKey(card.id, finish)) ?? null : null
    const foil = finish !== null && finish !== 'nonfoil'
    return {
      photo: {
        id: r.id, uuid: r.uuid, takenAt: r.takenAt, printingId: card ? card.id : null, finish: r.finish, sessionId: r.sessionId,
        name: card?.name ?? null, setCode: card?.setCode ?? null, setName: card?.setName ?? null, collectorNumber: card?.collectorNumber ?? null,
        imageNormal: card?.imageNormal ?? null, finishes: card?.finishes ?? null,
      },
      finish, idProduct, foil,
      owned: card ? owned.get(`${card.id} ${Number(foil)}`) ?? 0 : 0,
      problem: !card ? 'Pick the card' : idProduct === null ? "Not sold on Cardmarket, can't be added" : null,
      canBeCommander: !!card && canBeCommander(card),
      anyNumber: !!card && anyNumber(card),
      versions: options(r).flatMap((id) => { const p = cards.get(id); return p ? [cardOf(p)] : [] }),
    }
  })
}

/** versionPicked: this printing answers "which version?"; another printing does so by itself. */
export async function updateScan(id: number, to: { printingId: string; finish: ScanFinish | null; versionPicked?: boolean }): Promise<void> {
  const [done] = await change([{
    sql: `UPDATE scan SET version_options = IIF(:picked OR printing_id IS NOT :printing, NULL, version_options), printing_id = :printing, finish = :finish
          WHERE id = :id AND state = 'pending'`,
    params: { id, printing: to.printingId, finish: to.finish, picked: !!to.versionPicked },
  }])
  if (!done.count) throw new Refused('That scan is no longer waiting')
}

const leaveList = (ids: number[]): Step =>
  ({ sql: "UPDATE scan SET state = 'skipped' WHERE state = 'pending' AND id IN (SELECT value FROM json_each(:ids))", params: { ids } })

export const skipScan = async (id: number): Promise<void> => { await change([leaveList([id])]) }

/**
 * add: into the collection, one copy each; skip: off the list, but still in the deck; remove: off the list and not in the deck
 * (the scanner read the same card twice). Scans that can't be added stay on the list and are reported.
 */
export async function acceptScans(add: number[], skip: number[], deck?: ScanDeckTarget, remove: number[] = []): Promise<ScanImportOutcome> {
  if (new Set([...add, ...skip, ...remove]).size < add.length + skip.length + remove.length) throw new Refused('A scan is on two lists')
  const waiting = new Map((await scansToAdd()).map((e) => [e.photo.id, e]))
  const entries = (ids: number[]) => ids.flatMap((id) => { const e = waiting.get(id); return e ? [e] : [] })
  const good = entries(add).filter((e) => !e.problem)
  const leaving = entries([...skip, ...remove]).map((e) => e.photo.id)
  const steps: Step[] = []
  for (const e of good) {
    steps.push(addStep({ idProduct: e.idProduct!, quantity: 1, foil: e.foil, note: 'Scanned' }), {
      sql: "UPDATE scan SET state = 'added', copy_no = :copy WHERE id = :id", params: { id: e.photo.id, copy: { step: steps.length } },
    })
  }
  if (leaving.length) steps.push(leaveList(leaving))
  let deckStep: number | null = null
  const forDeck = deck ? entries([...add, ...skip]).filter((e) => e.photo.printingId) : []
  if (deck) {
    if (deck.deckId && !(await first('SELECT id FROM deck WHERE id = :id', { id: deck.deckId }))) throw new Refused('No such deck')
    if (!deck.deckId) deckStep = steps.push(createStep(deck.newName, deck.format)) - 1
    const target = deck.deckId ?? { step: deckStep! }
    const commanders = new Set(deck.commanders)
    for (const e of forDeck) steps.push(addCardStep(target, commanders.has(e.photo.id) ? 'commander' : 'main', e.photo.printingId!, e.finish!, 1))
    if (deck.deckId) steps.push(touch(deck.deckId))
  }
  const done = await change(steps)
  return {
    added: good.length, skipped: leaving.length, notAdded: add.filter((id) => !good.some((e) => e.photo.id === id)),
    deckId: deckStep === null ? deck?.deckId ?? null : done[deckStep].row, deckCards: forDeck.length,
  }
}

// ----- sessions -----

const SESSION = `
  SELECT s.id, s.name, s.started_at, s.ended_at, COUNT(c.id) AS scanned, COUNT(IIF(c.state = 'pending', 1, NULL)) AS pending
  FROM scan_session s LEFT JOIN scan c ON c.session_id = s.id`

/** Newest first. */
export const scanSessions = () => query<ScanSession>(`${SESSION} GROUP BY s.id ORDER BY s.id DESC`)

/** The open session; without one, the next card scanned starts one. */
export const currentScanSession = async (): Promise<ScanSession | null> =>
  await first<ScanSession>(`${SESSION} WHERE s.ended_at IS NULL GROUP BY s.id ORDER BY s.id DESC LIMIT 1`) ?? null

/** Ends the open session and starts a new one, named after the time when it gets no name. */
export async function startScanSession(name?: string): Promise<ScanSession> {
  const time = new Date().toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }).replace(',', '')
  const [, added] = await change([
    { sql: 'UPDATE scan_session SET ended_at = :now WHERE ended_at IS NULL', params: { now: now() } },
    { sql: 'INSERT INTO scan_session (name, started_at) VALUES (:name, :now)', params: { name: name?.trim() || `Scan session ${time}`, now: now() } },
  ])
  return session(added.row)
}

export async function endScanSession(id: number): Promise<ScanSession> {
  await change([{ sql: 'UPDATE scan_session SET ended_at = :now WHERE id = :id AND ended_at IS NULL', params: { id, now: now() } }])
  return session(id)
}

async function session(id: number): Promise<ScanSession> {
  const found = await first<ScanSession>(`${SESSION} WHERE s.id = :id GROUP BY s.id`, { id })
  if (!found) throw new Refused('No such session')
  return found
}

/** Its waiting cards leave the list without being added; cards already added stay. null: the scans without a session. */
export async function deleteScanSession(id: number | null): Promise<void> {
  await change([
    { sql: "UPDATE scan SET state = 'skipped' WHERE state = 'pending' AND session_id IS :id", params: { id } },
    { sql: 'DELETE FROM scan_session WHERE id = :id', params: { id } },
  ])
}
