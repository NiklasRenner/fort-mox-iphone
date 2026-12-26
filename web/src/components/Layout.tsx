import { useEffect, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { NavLink, Outlet, useLocation } from 'react-router'
import { api } from '../api/client'
import { inApp, isNative, theShell } from '../phone/shell'
import { onScroll, scrolledTo, scrollTo } from '../lib/scroller'
import WelcomePage from '../pages/WelcomePage'
import { CardsIcon, DecksIcon, HomeIcon, MarketIcon, ScanIcon } from './icons'
import UpdateBanner from './UpdateBanner'

export default function Layout() {
  // the tab you're already on takes you to its top (another page starts there by itself, see useScrollPlace)
  const { pathname, search } = useLocation()
  const native = inApp() && isNative(pathname)
  useEffect(() => { if (native) void theShell().open!(pathname + search) }, [native, pathname, search])
  const toTop = (e: React.MouseEvent) => {
    if ((e.target as Element).closest('a')?.pathname === pathname) scrollTo(0)
  }
  // the clock needs a shade behind it only once something can scroll up there
  const [scrolled, setScrolled] = useState(false)
  useEffect(() => onScroll(() => setScrolled(scrolledTo() > 8)), [])
  const status = useQuery({ queryKey: ['status'], queryFn: api.status })
  if (native) return null
  if (status.data?.products === 0) return <WelcomePage />
  return (
    <div className={`shell ${inApp() ? 'in-app' : ''}`}>
      <div className="scroller">
        <UpdateBanner />
        <main className="page">
          <Outlet />
        </main>
      </div>
      <div className={`clock-fade ${scrolled ? 'on' : ''}`} aria-hidden />
      {/* within reach of a thumb */}
      {!inApp() && <nav className="nav" onClick={toTop}>
        <NavLink to="/" end><HomeIcon />Home</NavLink>
        <NavLink to="/cards"><CardsIcon />Cards</NavLink>
        <NavLink to="/scan"><ScanIcon />Scan</NavLink>
        <NavLink to="/decks"><DecksIcon />Decks</NavLink>
        <NavLink to="/market"><MarketIcon />Market</NavLink>
      </nav>}
    </div>
  )
}
