import { Navigate, Route, Routes } from 'react-router'
import Layout from './components/Layout'
import SettingsLayout from './components/SettingsLayout'
import BackupPage from './pages/BackupPage'
import CardDataPage from './pages/CardDataPage'
import DataPage from './pages/DataPage'
import LicencesPage from './pages/LicencesPage'
import OrderPage from './pages/OrderPage'
import OrdersPage from './pages/OrdersPage'
import { useScrollPlace } from './lib/useScrollPlace'

/** The pages that are still made as web pages. The app has all others itself (App/Pages), see phone/shell.ts. */
export default function App() {
  useScrollPlace()
  return (
    <Routes>
      <Route element={<Layout />}>
        <Route path="settings" element={<SettingsLayout />}>
          <Route index element={<Navigate to="data" replace />} />
          <Route path="data" element={<DataPage />} />
          <Route path="orders" element={<OrdersPage />} />
          <Route path="orders/:id" element={<OrderPage />} />
          <Route path="card-data" element={<CardDataPage />} />
          <Route path="backup" element={<BackupPage />} />
          <Route path="licences" element={<LicencesPage />} />
        </Route>
        <Route path="*" element={<p className="empty">Nothing here.</p>} />
      </Route>
    </Routes>
  )
}
