import { useQuery } from '@tanstack/react-query'
import { NavLink, Outlet, useLocation } from 'react-router'
import { api } from '../api/client'
import WelcomePage from '../pages/WelcomePage'
import { CardsIcon, DecksIcon, HomeIcon, MarketIcon, ScanIcon } from './icons'
import UpdateBanner from './UpdateBanner'

export default function Layout() {
  // the tab you're already on takes you to its top (another page starts there by itself, see useScrollPlace)
  const { pathname } = useLocation()
  const toTop = (e: React.MouseEvent) => {
    if ((e.target as Element).closest('a')?.pathname === pathname) window.scrollTo(0, 0)
  }
  const status = useQuery({ queryKey: ['status'], queryFn: api.status })
  if (status.data?.products === 0) return <WelcomePage />
  return (
    <div className="shell">
      {/* what scrolls up under the clock fades out behind it */}
      <div className="clock-fade" aria-hidden />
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
    </div>
  )
}
