/**
 * Deck lists as text, the way Moxfield, Arena and most deck sites write them, and back. No database here.
 *   1 Caesar, Legion's Emperor (PIP) 529 *F*
 *   1 Dollmaker's Shop / Porcelain Gallery (DSK) 4
 *   SIDEBOARD:
 *   1 Grave Pact
 * Set, number and quantity may be missing; *F* is foil, *E* etched; #tags are ignored. Headings (Commander, Deck,
 * Sideboard, Maybeboard) set the board of the lines after them.
 */
import type { DeckBoard, DeckFinish, DeckLineProblem } from '../api/types'

/** `board` is null when no heading came before the line. */
export interface DeckLine {
  lineNo: number; raw: string; board: DeckBoard | null; quantity: number; name: string; setCode: string | null; collectorNumber: string | null
  finish: DeckFinish
}
export interface DeckList { lines: DeckLine[]; problems: DeckLineProblem[]; hasCommanderHeading: boolean }

const CARD = /^(?:(\d+)\s*[xX]?\s+)?(.+?)(?:\s+\(([A-Za-z0-9]{2,8})\)(?:\s+([^\s*]+))?)?((?:\s+\*[A-Za-z]+\*)*)$/
const HEADING = /^(?:\/\/\s*)?([A-Za-z ]+?)\s*:?\s*(?:\(\d+\))?$/
const BOARDS: Record<string, DeckBoard> = {
  commander: 'commander', commanders: 'commander', deck: 'main', main: 'main', mainboard: 'main', 'main deck': 'main', companion: 'main',
  sideboard: 'maybe', side: 'maybe', maybeboard: 'maybe', maybe: 'maybe', considering: 'maybe',
}
const IGNORED = ['about', 'tokens', 'attractions', 'stickers', 'planes', 'schemes']

export function parseDeckText(text: string): DeckList {
  const out: DeckList = { lines: [], problems: [], hasCommanderHeading: false }
  let board: DeckBoard | null = null
  let about = false // inside Arena's "About" block ("Name My Deck")
  text.split(/\r\n|\r|\n/).forEach((raw, i) => {
    let s = raw.trim()
    if (!s) return
    const heading = HEADING.exec(s)?.[1].trim().toLowerCase() ?? ''
    if (BOARDS[heading]) {
      board = BOARDS[heading]
      about = false
      out.hasCommanderHeading ||= board === 'commander'
      return
    }
    if (IGNORED.includes(heading)) { about = heading === 'about'; return }
    if (s.startsWith('//') || s.startsWith('#')) return
    if (about && /^name /i.test(s)) return
    s = s.replace(/\s+#\S.*$/, '') // Moxfield's tags: "1 Sol Ring (CMM) 703 #Ramp #!Staple"
    const m = CARD.exec(s)
    const problem = (message: string) => out.problems.push({ lineNo: i + 1, raw, message })
    if (!m) { problem("Couldn't read this line"); return }
    const quantity = m[1] === undefined ? 1 : Number(m[1])
    if (quantity <= 0) { problem('Quantity must be at least 1'); return }
    const marks = m[5].toUpperCase()
    out.lines.push({
      lineNo: i + 1, raw, board, quantity,
      // "Shop / Gallery" (Moxfield) and "Shop // Gallery" (Scryfall) are the same card
      name: m[2].trim().replace(/\s+\/{1,2}\s+/g, ' // ').replaceAll('’', "'"),
      setCode: m[3]?.toLowerCase() ?? null, collectorNumber: m[4] ?? null,
      finish: marks.includes('*E*') ? 'etched' : marks.includes('*F*') ? 'foil' : 'nonfoil',
    })
  })
  return out
}

export interface DeckEntry { board: DeckBoard; quantity: number; name: string; setCode: string | null; collectorNumber: string | null; finish: DeckFinish }

/** Commanders first, then the deck by name, then the maybeboard under "SIDEBOARD:", where Moxfield keeps it. */
export function formatDeck(cards: DeckEntry[]): string {
  let out = ''
  let maybe = false
  for (const c of cards) {
    if (c.board === 'maybe' && !maybe) {
      out += `${out ? '\n' : ''}SIDEBOARD:\n`
      maybe = true
    }
    const set = c.setCode ? ` (${c.setCode.toUpperCase()})${c.collectorNumber ? ` ${c.collectorNumber}` : ''}` : ''
    out += `${c.quantity} ${c.name.replaceAll(' // ', ' / ')}${set}${{ foil: ' *F*', etched: ' *E*', nonfoil: '' }[c.finish]}\n`
  }
  return out
}
