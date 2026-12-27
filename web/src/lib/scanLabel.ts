/**
 * What tells a marked version from the regular card (a copy from The List, or Scryfall's numbering for stamped cards:
 * "190p", "190s", "190z"), or null for a regular card.
 */
export function stampOf(c: { setCode: string; collectorNumber: string }): string | null {
  if (c.setCode.toLowerCase() === 'plst') return 'The List: small symbol left of the number'
  const [, suffix] = /^\d+([psz])$/.exec(c.collectorNumber) ?? []
  if (suffix === 'z') return 'Serial number'
  if (!suffix || !c.setCode.toLowerCase().startsWith('p') || c.setCode.length < 4) return null
  return suffix === 'p' ? 'Planeswalker stamp' : 'Date stamp'
}
