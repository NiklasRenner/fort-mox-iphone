/**
 * The part of the screen that scrolls. The window itself never does: the tabs and the clock's shade lie beside this
 * part instead of being pinned over a moving page, where iPhones now and then left them behind.
 */
export const scroller = () => document.querySelector('.scroller')

export const scrollTo = (y: number) => scroller()?.scrollTo(0, y)

export const scrolledTo = () => scroller()?.scrollTop ?? 0

/** Calls back on every scroll of the page, not of the rows and lists inside it. */
export function onScroll(call: () => void) {
  const heard = (e: Event) => { if (e.target === scroller()) call() }
  document.addEventListener('scroll', heard, { passive: true, capture: true })  // scrolling doesn't bubble
  return () => document.removeEventListener('scroll', heard, { capture: true })
}
