import { Navigate, Route, Routes } from 'react-router'
import Layout from './components/Layout'
import SettingsLayout from './components/SettingsLayout'
import BackupPage from './pages/BackupPage'
import CardDataPage from './pages/CardDataPage'
import CardPage from './pages/CardPage'
import CardsPage from './pages/CardsPage'
import DeckImportPage from './pages/DeckImportPage'
import DeckPage from './pages/DeckPage'
import DecksPage from './pages/DecksPage'
import HomePage from './pages/HomePage'
import DataPage from './pages/DataPage'
import MarketPage from './pages/MarketPage'
import OrderPage from './pages/OrderPage'
import OrdersPage from './pages/OrdersPage'
import ScanAddPage from './pages/ScanAddPage'
import ScanPage from './pages/ScanPage'
import { useScrollPlace } from './lib/useScrollPlace'

export default function App() {
  useScrollPlace()
  return (
    <Routes>
      <Route element={<Layout />}>
        <Route index element={<HomePage />} />
        <Route path="cards" element={<CardsPage />} />
        <Route path="decks" element={<DecksPage />} />
        <Route path="decks/import" element={<DeckImportPage />} />
        <Route path="decks/:id" element={<DeckPage />} />
        <Route path="market" element={<MarketPage />} />
        <Route path="scan" element={<ScanPage />} />
        <Route path="scan/add" element={<ScanAddPage />} />
        <Route path="card/:id" element={<CardPage />} />
        <Route path="settings" element={<SettingsLayout />}>
          <Route index element={<Navigate to="data" replace />} />
          <Route path="data" element={<DataPage />} />
          <Route path="orders" element={<OrdersPage />} />
          <Route path="orders/:id" element={<OrderPage />} />
          <Route path="card-data" element={<CardDataPage />} />
          <Route path="backup" element={<BackupPage />} />
        </Route>
        <Route path="*" element={<p className="empty">Nothing here.</p>} />
      </Route>
    </Routes>
  )
}
