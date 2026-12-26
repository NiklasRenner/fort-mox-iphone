import { useEffect, useLayoutEffect, useRef } from 'react'
import { useLocation, useNavigationType } from 'react-router'
import { onScroll, scroller, scrolledTo, scrollTo } from './scroller'

/** How long a page that is still loading gets to grow back to where you were. */
const WAIT_MS = 3000

/**
 * Where the page is scrolled to when you move around: another page (or another card, or deck) starts at the top, and
 * the browser's back and forward return to where you were. A change within a page, such as a filter or a search that
 * only changes the address's query, never scrolls.
 */
export function useScrollPlace() {
  const { key, pathname } = useLocation()
  const type = useNavigationType()
  const places = useRef(new Map<string, number>())
  const here = useRef({ key, pathname })

  useEffect(() => onScroll(() => { places.current.set(here.current.key, scrolledTo()) }), [])

  useLayoutEffect(() => {
    const samePage = here.current.pathname === pathname
    if (samePage && here.current.key !== key) places.current.set(key, scrolledTo())
    here.current = { key, pathname }
    if (samePage) return
    if (type !== 'POP') { scrollTo(0); return }
    return goBackTo(places.current.get(key) ?? 0)
  }, [key, pathname, type])
}

/** Scrolls there now, or as soon as the page is long enough, unless you start scrolling yourself first. */
function goBackTo(y: number) {
  scrollTo(y)
  if (typeof ResizeObserver === 'undefined' || Math.abs(scrolledTo() - y) < 2) return
  const stop = () => {
    observer.disconnect()
    clearTimeout(timer)
    for (const e of ['wheel', 'touchstart', 'keydown', 'pointerdown']) window.removeEventListener(e, stop)
  }
  const observer = new ResizeObserver(() => {
    scrollTo(y)
    if (Math.abs(scrolledTo() - y) < 2) stop()
  })
  const timer = setTimeout(stop, WAIT_MS)
  for (const e of ['wheel', 'touchstart', 'keydown', 'pointerdown']) window.addEventListener(e, stop, { passive: true })
  const page = scroller()?.querySelector('.page')
  if (page) observer.observe(page)
  return stop
}
