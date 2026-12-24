import type { ScanCard, ScanFinish, ScanToAdd } from '../api/types'

export const FINISH_LABEL: Record<ScanFinish, string> = { nonfoil: 'Normal', foil: 'Foil', etched: 'Etched' }

/** The finishes a printing comes in, in a fixed order. Unknown: normal and foil. */
export function finishesOf(card: Pick<ScanCard, 'finishes'> | null | undefined): ScanFinish[] {
  const known = (card?.finishes ?? '').split(',').map((f) => f.trim())
  const list = (['nonfoil', 'foil', 'etched'] as const).filter((f) => known.includes(f))
  return list.length ? list : ['nonfoil', 'foil']
}

/** A scan's card, as CardImage wants it. */
export function cardOf(e: ScanToAdd) {
  return { name: e.photo.name ?? '', imageNormal: e.photo.imageNormal, setName: e.photo.setName ?? '' }
}

/**
 * What tells a marked version from the regular card (a copy from The List, or Scryfall's numbering for stamped cards:
 * "190p", "190s", "190z"), or null for a regular card.
 */
export function stampOf(c: ScanCard): string | null {
  if (c.setCode.toLowerCase() === 'plst') return 'The List: small symbol left of the number'
  const [, suffix] = /^\d+([psz])$/.exec(c.collectorNumber) ?? []
  if (suffix === 'z') return 'Serial number'
  if (!suffix || !c.setCode.toLowerCase().startsWith('p') || c.setCode.length < 4) return null
  return suffix === 'p' ? 'Planeswalker stamp' : 'Date stamp'
}
