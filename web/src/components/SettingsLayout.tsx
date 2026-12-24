import { NavLink, Outlet } from 'react-router'
import { SETTINGS_ART } from '../lib/pageArt'
import PageArt from './PageArt'

/** Settings: the things you set up or check now and then, with a side menu. */
const settingsSections = [
  { to: 'data', label: 'Import', hint: 'Orders and prices' },
  { to: 'orders', label: 'Orders', hint: 'Everything you bought' },
  { to: 'card-data', label: 'Card data', hint: 'How cards were matched' },
  { to: 'backup', label: 'Backup', hint: 'Your data in a file' },
] as const

export default function SettingsLayout() {
  return (
    <div className="settings">
      <PageArt {...SETTINGS_ART} />
      <nav className="side-nav" aria-label="Settings">
        <div className="side-nav-title">Settings</div>
        {settingsSections.map((s) => (
          <NavLink key={s.to} to={s.to}>
            <span>{s.label}</span>
            <span className="side-nav-hint">{s.hint}</span>
          </NavLink>
        ))}
      </nav>
      <div className="settings-body">
        <Outlet />
      </div>
    </div>
  )
}
