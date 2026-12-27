import { useEffect, useState } from 'react'
import { Outlet, useLocation } from 'react-router'
import { inApp, isNative, theShell } from '../phone/shell'
import { onScroll, scrolledTo } from '../lib/scroller'
import UpdateBanner from './UpdateBanner'

/** Around every web page. A link to a page that the app has itself opens that one instead. */
export default function Layout() {
  const { pathname, search } = useLocation()
  const native = inApp() && isNative(pathname)
  useEffect(() => { if (native) void theShell().open!(pathname + search) }, [native, pathname, search])
  // the clock needs a shade behind it only once something can scroll up there
  const [scrolled, setScrolled] = useState(false)
  useEffect(() => onScroll(() => setScrolled(scrolledTo() > 8)), [])
  if (native) return null
  return (
    <div className="shell">
      <div className="scroller">
        <UpdateBanner />
        <main className="page">
          <Outlet />
        </main>
      </div>
      <div className={`clock-fade ${scrolled ? 'on' : ''}`} aria-hidden />
    </div>
  )
}
