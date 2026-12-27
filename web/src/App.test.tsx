// @vitest-environment jsdom
import { cleanup, render, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { MemoryRouter, useLocation, useParams } from 'react-router'
import App from './App'

// Pages are replaced by stand-ins that say where they are: this test is about routing only.
vi.mock('./components/Layout', async () => {
  const { Outlet } = await import('react-router')
  return { default: () => <Outlet /> }
})
const { stub } = vi.hoisted(() => ({
  stub: (name: string) => ({ default: function Stub() { return <p>{name} {useLocation().pathname}</p> } }),
}))
vi.mock('./pages/DataPage', () => stub('data'))
vi.mock('./pages/OrdersPage', () => stub('orders'))
vi.mock('./pages/OrderPage', () => ({ default: function Order() { return <p>order {useParams().id} {useLocation().pathname}</p> } }))
vi.mock('./pages/CardDataPage', () => stub('card-data'))
vi.mock('./pages/BackupPage', () => stub('backup'))
vi.mock('./pages/ScanAddPage', () => stub('add'))

function at(path: string) {
  render(<MemoryRouter initialEntries={[path]}><App /></MemoryRouter>)
}

describe('routes', () => {
  afterEach(cleanup)

  it.each([
    ['/settings', 'data /settings/data'],
    ['/settings/orders/42', 'order 42 /settings/orders/42'],
    ['/settings/backup', 'backup /settings/backup'],
    ['/scan/add', 'add /scan/add'],
  ])('%s shows the right page', (path, text) => {
    at(path)
    expect(screen.getByText(text)).toBeTruthy()
  })
})
