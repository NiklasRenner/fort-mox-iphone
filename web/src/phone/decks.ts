/** Decks: each card with its Scryfall data, today's value, how many you own and whether the format allows it. */
import type { Deck, DeckBoard, DeckCard, DeckFinish, DeckImportReport, DeckLineProblem, DeckPrinting, DeckSummary, DeckView } from '../api/types'
import { COMMANDER_FORMATS, DUEL_COMMANDER, FORMATS, WUBRG, formatKey } from './cardQuery'
import { summaries } from './catalog'
import { Refused, change, first, now, query, type Step, type StepRow } from './db'
import { formatDeck, parseDeckText, type DeckLine } from './deckText'
import { copyValue } from './prices'
import { anyNumber, byIds, byName, bySetAndNumber, canBeCommander, finishList, listingKey, listings, ownedCopies, printingsOf, type Printing } from './printings'

interface Row { id: number; deckId: number; board: DeckBoard; scryfallId: string; finish: DeckFinish; quantity: number }

const BOARDS: DeckBoard[] = ['commander', 'main', 'maybe']
const COMMANDER_DECK_SIZE = 100

export async function decks(): Promise<DeckView[]> {
  const [all, rows] = await Promise.all([
    query<Deck>('SELECT * FROM deck ORDER BY updated_at DESC, id DESC'), query<Row>('SELECT * FROM deck_card ORDER BY id'),
  ])
  return view(all, rows)
}

export async function deck(id: number): Promise<DeckView> {
  const [one] = await view(await query<Deck>('SELECT * FROM deck WHERE id = :id', { id }),
    await query<Row>('SELECT * FROM deck_card WHERE deck_id = :id ORDER BY id', { id }))
  if (!one) throw new Refused('No such deck')
  return one
}

async function view(all: Deck[], rows: Row[]): Promise<DeckView[]> {
  const info = await byIds(rows.map((r) => r.scryfallId))
  const [selling, owned] = await Promise.all([
    listings(rows.map((r) => ({ printingId: r.scryfallId, finish: r.finish }))),
    ownedCopies([...info.values()].flatMap((p) => p.oracleId ?? [])),
  ])
  const prices = await summaries(selling.values())

  return all.map((d) => {
    const mine = rows.filter((r) => r.deckId === d.id)
    const commanderFormat = COMMANDER_FORMATS.includes(d.format)
    const identities = mine.filter((r) => r.board === 'commander').flatMap((r) => info.get(r.scryfallId)?.colorIdentity ?? [])
    const identity = identities.length ? [...WUBRG].filter((c) => identities.some((i) => i.includes(c))).join('') : null
    // copies of a card on the commander and main boards together
    const played = new Map<string, number>()
    for (const r of mine) {
      const card = info.get(r.scryfallId)?.oracleId
      if (card && r.board !== 'maybe') played.set(card, (played.get(card) ?? 0) + r.quantity)
    }
    const cards = mine.map((r): DeckCard => {
      const p = info.get(r.scryfallId)
      const idProduct = selling.get(listingKey(r.scryfallId, r.finish)) ?? null
      const price = idProduct === null ? undefined : prices.get(idProduct)
      const standing = p && standingIn(p, d.format)
      return {
        id: r.id, board: r.board, quantity: r.quantity, finish: r.finish, scryfallId: r.scryfallId,
        oracleId: p?.oracleId ?? null,
        name: p?.name ?? price?.name ?? 'Unknown card',
        setCode: p?.setCode ?? null, setName: p?.setName ?? null, collectorNumber: p?.collectorNumber ?? null, manaCost: p?.manaCost ?? null,
        typeLine: p?.typeLine ?? null, cmc: p?.cmc ?? null, colorIdentity: p?.colorIdentity ?? null, finishes: p ? finishList(p) : [],
        imageNormal: p?.imageNormal ?? null, imageArtCrop: p?.imageArtCrop ?? null, imageBack: p?.imageBack ?? null, artist: p?.artist ?? null,
        gameChanger: !!p?.gameChanger, canBeCommander: !!p && canBeCommander(p),
        idProduct, unitValueCents: price ? copyValue(price.value, price.valueFoil, r.finish !== 'nonfoil') : null,
        owned: owned.byCard.get(p?.oracleId ?? '') ?? 0, ownedPrinting: owned.byPrinting.get(r.scryfallId) ?? 0,
        legal: standing ? standing === 'legal' || standing === 'restricted' : null,
        bannedAsCommander: d.format === DUEL_COMMANDER && standing === 'restricted' && r.board === 'commander',
        outsideIdentity: commanderFormat && identity !== null && [...(p?.colorIdentity ?? '')].some((c) => !identity.includes(c)),
        tooMany: commanderFormat && !!p && !anyNumber(p) && r.board !== 'maybe' && (played.get(p.oracleId ?? '') ?? 0) > 1,
      }
    })
    const name = (c: DeckCard) => c.name.toLowerCase()
    cards.sort((a, b) => BOARDS.indexOf(a.board) - BOARDS.indexOf(b.board) || (name(a) < name(b) ? -1 : name(a) > name(b) ? 1 : 0))
    return { deck: d, summary: summary(cards, identity), cards }
  })
}

/** Scryfall's word for the card in that format: legal, not_legal, restricted or banned. */
const standingIn = (p: Printing, format: string): string | undefined =>
  p.legalities && FORMATS.includes(format) ? (JSON.parse(p.legalities) as Record<string, string>)[format] : undefined

function summary(all: DeckCard[], colorIdentity: string | null): DeckSummary {
  const cards = all.filter((c) => c.board !== 'maybe')
  const commanders = cards.filter((c) => c.board === 'commander')
  const art = (c: DeckCard) => c.imageArtCrop ?? c.imageNormal
  const face = commanders.find(art) ?? cards.find(art)
  const out: DeckSummary = {
    cards: 0, maybe: all.reduce((n, c) => n + (c.board === 'maybe' ? c.quantity : 0), 0), valueCents: 0, ownedCards: 0, missingValueCents: 0,
    colorIdentity, gameChangers: cards.filter((c) => c.gameChanger).length,
    commanderArt: face ? art(face) : null, commanderArtist: face?.artist ?? null, commanders: commanders.map((c) => c.name),
  }
  // what the collection still has of each card, handed out to the deck's rows in order
  const left = new Map<string, number>()
  for (const c of cards) {
    const have = c.oracleId ? left.get(c.oracleId) ?? c.owned : 0
    const covered = Math.min(have, c.quantity)
    if (c.oracleId) left.set(c.oracleId, have - covered)
    out.cards += c.quantity
    out.ownedCards += covered
    out.valueCents += (c.unitValueCents ?? 0) * c.quantity
    out.missingValueCents += (c.unitValueCents ?? 0) * (c.quantity - covered)
  }
  return out
}

// ----- changes -----

const cleanName = (name?: string | null) => name?.trim() || 'Untitled deck'

function cleanFormat(format?: string | null): string {
  if (!format?.trim()) return 'commander'
  const f = formatKey(format)
  if (!FORMATS.includes(f)) throw new Refused(`Unknown format ${format}`)
  return f
}

export const createStep = (name?: string | null, format?: string | null): Step => ({
  sql: 'INSERT INTO deck (name, format, created_at, updated_at) VALUES (:name, :format, :now, :now)',
  params: { name: cleanName(name), format: cleanFormat(format), now: now() },
})
export const touch = (id: number): Step => ({ sql: 'UPDATE deck SET updated_at = :now WHERE id = :id', params: { id, now: now() } })
/** A printing and finish that is already on that board just gets more copies. */
export const addCardStep = (deckId: number | StepRow, board: DeckBoard, scryfallId: string, finish: DeckFinish, quantity: number): Step => ({
  sql: `INSERT INTO deck_card (deck_id, board, scryfall_id, finish, quantity, added_at) VALUES (:deck, :board, :card, :finish, :quantity, :now)
        ON CONFLICT (deck_id, board, scryfall_id, finish) DO UPDATE SET quantity = quantity + excluded.quantity`,
  params: { deck: deckId, board, card: scryfallId, finish, quantity, now: now() },
})
const removeStep = (deckId: number, cardId: number): Step => ({
  sql: 'DELETE FROM deck_card WHERE deck_id = :deck AND id = :card', params: { deck: deckId, card: cardId },
})

async function requireDeck(id: number): Promise<Deck> {
  const found = await first<Deck>('SELECT * FROM deck WHERE id = :id', { id })
  if (!found) throw new Refused('No such deck')
  return found
}

export async function createDeck(d: { name: string; format?: string }): Promise<{ id: number }> {
  return { id: (await change([createStep(d.name, d.format)]))[0].row }
}

export async function updateDeck(id: number, d: { name: string; format: string; description: string | null }): Promise<void> {
  await change([{
    sql: 'UPDATE deck SET name = :name, format = :format, description = :description, updated_at = :now WHERE id = :id',
    params: { id, name: cleanName(d.name), format: cleanFormat(d.format), description: d.description, now: now() },
  }])
}

export const deleteDeck = async (id: number): Promise<void> => { await change([{ sql: 'DELETE FROM deck WHERE id = :id', params: { id } }]) }

export interface NewDeckCard { scryfallId?: string; idProduct?: number; finish?: DeckFinish; board?: DeckBoard; quantity?: number }

/** Without a finish: the listing's own when Cardmarket sells it by finish, else the printing's first. */
export async function deckPrinting(c: NewDeckCard): Promise<{ id: string; finish: DeckFinish }> {
  let { scryfallId: printing, finish } = c
  if (!printing && c.idProduct !== undefined) {
    const listing = await first<{ printingId: string | null; finish: DeckFinish | null }>(
      'SELECT COALESCE(printing_id, scryfall_id) AS printing_id, finish FROM product WHERE id_product = :id', { id: c.idProduct })
    if (!listing?.printingId) throw new Refused("That card isn't tied to a Scryfall printing, so it can't go in a deck")
    printing = listing.printingId
    // a special foil (surge, ripple ...) is a foil to a deck
    finish ??= listing.finish ? (['nonfoil', 'etched'].includes(listing.finish) ? listing.finish : 'foil') : undefined
  }
  const p = printing ? (await byIds([printing])).get(printing) : undefined
  if (!p) throw new Refused('Unknown printing')
  return { id: p.id, finish: finish ?? finishList(p)[0] ?? 'nonfoil' }
}

export async function addDeckCard(deckId: number, c: NewDeckCard): Promise<{ id: number }> {
  await requireDeck(deckId)
  const { id: card, finish } = await deckPrinting(c)
  const board = c.board ?? 'main'
  await change([addCardStep(deckId, board, card, finish, Math.max(1, c.quantity ?? 1)), touch(deckId)])
  const row = await first<{ id: number }>('SELECT id FROM deck_card WHERE deck_id = :deckId AND board = :board AND scryfall_id = :card AND finish = :finish',
    { deckId, board, card, finish })
  return { id: row!.id }
}

export interface DeckCardChange { quantity?: number; board?: DeckBoard; scryfallId?: string; finish?: DeckFinish }

/** Quantity 0 removes the row. Moving onto a row with the same printing and finish merges the two. */
export async function changeDeckCard(deckId: number, cardId: number, c: DeckCardChange): Promise<void> {
  const row = await first<Row>('SELECT * FROM deck_card WHERE deck_id = :deckId AND id = :cardId', { deckId, cardId })
  if (!row) throw new Refused('No such card in this deck')
  const to = { quantity: c.quantity ?? row.quantity, board: c.board ?? row.board, scryfallId: c.scryfallId ?? row.scryfallId, finish: c.finish ?? row.finish }
  if (to.scryfallId !== row.scryfallId && !(await byIds([to.scryfallId])).size) throw new Refused(`Unknown printing ${to.scryfallId}`)
  const stays = to.board === row.board && to.scryfallId === row.scryfallId && to.finish === row.finish
  await change([
    ...(to.quantity <= 0 ? [removeStep(deckId, cardId)]
      : stays ? [{ sql: 'UPDATE deck_card SET quantity = :quantity WHERE id = :cardId', params: { quantity: to.quantity, cardId } }]
      : [removeStep(deckId, cardId), addCardStep(deckId, to.board, to.scryfallId, to.finish, to.quantity)]),
    touch(deckId),
  ])
}

export const deckPrintings = (oracleId: string) => printingsOf(oracleId) as Promise<DeckPrinting[]>

export const exportDeck = async (id: number) => formatDeck((await deck(id)).cards)

// ----- import -----

export async function importDeck(d: { name: string; format?: string; text: string }): Promise<DeckImportReport> {
  const format = cleanFormat(d.format)
  const { steps, ...report } = await read(d.text, format, { step: 0 })
  const [created] = await change([createStep(d.name, format), ...steps])
  return { deckId: created.row, ...report }
}

export async function importIntoDeck(id: number, text: string, replace: boolean): Promise<DeckImportReport> {
  const { format } = await requireDeck(id)
  const { steps, ...report } = await read(text, format, id)
  const empty: Step[] = replace ? [{ sql: 'DELETE FROM deck_card WHERE deck_id = :id', params: { id } }] : []
  await change([...empty, ...steps, touch(id)])
  return { deckId: id, ...report }
}

interface Found { line: DeckLine; printing: Printing }

/**
 * Looks each line up by set and number, else by name. Lines that can't be read or found are reported as problems, and
 * those added but not quite as written as notes: never a silent guess.
 */
async function read(text: string, format: string, deckId: number | StepRow): Promise<{ steps: Step[] } & Omit<DeckImportReport, 'deckId'>> {
  const list = parseDeckText(text)
  const problems = [...list.problems], notes: DeckLineProblem[] = []
  const found: Found[] = []
  for (const line of list.lines) {
    const { lineNo, raw, setCode, collectorNumber, name } = line
    const exact = setCode && collectorNumber ? await bySetAndNumber(setCode, collectorNumber) : undefined
    let printing = exact && sameCard(exact.name, name) ? exact : undefined
    if (!printing) {
      printing = await byName(name, setCode)
      if (printing && setCode) {
        notes.push({
          lineNo, raw, message: `Printing ${setCode.toUpperCase()}${collectorNumber ? ` ${collectorNumber}` : ''} not found, used `
            + `${printing.setCode.toUpperCase()} ${printing.collectorNumber}`,
        })
      }
    }
    if (printing) found.push({ line, printing })
    else problems.push({ lineNo, raw, message: `No card called "${name}"` })
  }
  const commanders = COMMANDER_FORMATS.includes(format) && !list.hasCommanderHeading ? guessCommanders(found) : 0
  const steps = found.map(({ line, printing }, i) => {
    if (i < commanders) notes.push({ lineNo: line.lineNo, raw: line.raw, message: 'Listed first, so taken as the commander' })
    return addCardStep(deckId, i < commanders ? 'commander' : line.board ?? 'main', printing.id, line.finish, line.quantity)
  })
  return { steps, cards: found.reduce((n, f) => n + f.line.quantity, 0), problems, notes }
}

/**
 * Moxfield's plain export has no "Commander" heading: it lists the commanders first, then the rest by name. So the first
 * card is one when it can be, and either the deck has 100 cards or the second line breaks the alphabetical order.
 */
function guessCommanders(found: Found[]): number {
  const main = found.filter((f) => f.line.board === null)
  if (main.length < 2 || main[0] !== found[0]) return 0
  const name = (f: Found) => f.printing.name.toLowerCase()
  const [a, b, c] = main
  if (!canBeCommander(a.printing)) return 0
  if (c && canBeCommander(b.printing) && name(a) <= name(b) && name(b) > name(c)) return 2
  return main.reduce((n, f) => n + f.line.quantity, 0) === COMMANDER_DECK_SIZE || name(a) > name(b) ? 1 : 0
}

/** The card a line names, or its front face. */
function sameCard(printing: string, line: string): boolean {
  const front = (s: string) => s.toLowerCase().split(' // ')[0]
  return front(printing) === front(line)
}
