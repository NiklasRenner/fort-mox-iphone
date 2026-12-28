import { NavLink, Outlet } from 'react-router'
import { SETTINGS_ART } from '../lib/pageArt'
import PageArt from './PageArt'

/** Settings: the things you set up or check now and then, with a tab each. */
const settingsSections = [
  { to: 'data', label: 'Update' },
  { to: 'orders', label: 'Orders' },
  { to: 'backup', label: 'Backup' },
  { to: 'card-data', label: 'Matching' },
  { to: 'licences', label: 'Licences' },
] as const

export default function SettingsLayout() {
  return (
    <div className="settings">
      <PageArt {...SETTINGS_ART} />
      <h1 className="settings-title">Settings</h1>
      <nav className="side-nav" aria-label="Settings">
        {settingsSections.map((s) => (
          <NavLink key={s.to} to={s.to}>
            {s.label}
          </NavLink>
        ))}
      </nav>
      <div className="settings-body">
        <Outlet />
      </div>
    </div>
  )
}
