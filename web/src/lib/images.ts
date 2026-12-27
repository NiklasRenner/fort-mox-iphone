/**
 * Scryfall's pictures go through the app (App/Web/WebFiles.swift), which downloads each one once and keeps it. Anything else is
 * used as is.
 */
const CACHED_HOSTS = ['https://cards.scryfall.io/', 'https://svgs.scryfall.io/', 'https://backs.scryfall.io/']

export function cachedImage(url: string): string
export function cachedImage(url: string | null | undefined): string | null
export function cachedImage(url: string | null | undefined): string | null {
  if (!url) return null
  return CACHED_HOSTS.some((h) => url.startsWith(h)) ? `/image?url=${encodeURIComponent(url)}` : url
}
