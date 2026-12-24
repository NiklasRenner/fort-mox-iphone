import { useQuery } from '@tanstack/react-query'
import { useEffect, useState } from 'react'
import { Link, NavLink, Outlet, useLocation } from 'react-router'
import { api } from '../api/client'
import WelcomePage from '../pages/WelcomePage'
import Logo from './Logo'
import { CardsIcon, DecksIcon, HomeIcon, MarketIcon, ScanIcon } from './icons'
import UpdateBanner from './UpdateBanner'

export default function Layout() {
  // the bar is clear over the page's art and turns to glass once the page scrolls under it
  const [scrolled, setScrolled] = useState(false)
  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 8)
    onScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => window.removeEventListener('scroll', onScroll)
  }, [])
  // the tab you're already on takes you to its top (another page starts there by itself, see useScrollPlace)
  const { pathname } = useLocation()
  const toTop = (e: React.MouseEvent) => {
    if ((e.target as Element).closest('a')?.pathname === pathname) window.scrollTo(0, 0)
  }
  const status = useQuery({ queryKey: ['status'], queryFn: api.status })
  if (status.data?.products === 0) return <WelcomePage />
  return (
    <div className="shell">
      <header className={`topbar ${scrolled ? 'stuck' : ''}`} onClick={toTop}>
        {/* Not a tab stop: "Home" in the nav goes to the same page, so the logo needs no focus box. */}
        <Link to="/" className="brand" aria-label="Fort Mox home" tabIndex={-1} draggable={false}>
          <Logo />
          <span>Fort Mox</span>
        </Link>
        <div className="topbar-end">
          <NavLink to="/settings" className="icon-link" title="Settings: orders, prices, backup" aria-label="Settings">
            <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden fill="none" stroke="currentColor" strokeWidth="1.8"
                 strokeLinecap="round" strokeLinejoin="round">
              <circle cx="12" cy="12" r="3" />
              <path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z" />
            </svg>
          </NavLink>
        </div>
      </header>
      <UpdateBanner />
      <main className="page">
        <Outlet />
      </main>
      {/* within reach of a thumb */}
      <nav className="nav" onClick={toTop}>
        <NavLink to="/" end><HomeIcon />Home</NavLink>
        <NavLink to="/cards"><CardsIcon />Cards</NavLink>
        <NavLink to="/scan"><ScanIcon />Scan</NavLink>
        <NavLink to="/decks"><DecksIcon />Decks</NavLink>
        <NavLink to="/market"><MarketIcon />Market</NavLink>
      </nav>
      <footer className="footer">
        Card images and data from <a href="https://scryfall.com" target="_blank" rel="noreferrer">Scryfall</a>.
        Prices from Cardmarket's price guide. Magic: The Gathering is © Wizards of the Coast. Fort Mox is unofficial Fan Content permitted under the Fan Content Policy. Not approved/endorsed by Wizards.
      </footer>
    </div>
  )
}
