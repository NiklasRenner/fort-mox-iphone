// @vitest-environment jsdom
import { fireEvent, screen, waitFor } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import type { Status } from '../api/types'
import { openApp, textOf } from '../test/app'
import { card, entry, order, orderLine } from '../test/data'

describe('Home', () => {
  const summary = {
    cards: 4, uniquePrintings: 2, valueCents: 1200, paidCents: 500, pricedValueCents: 900, valuePrevCents: 1000,
    priceDate: '2026-12-20', previousPriceDate: '2026-11-20',
  }

  it('shows the value, what you paid and the cards that moved', async () => {
    openApp('/', { collectionSummary: summary, collection: [entry(card())], valueHistory: [] })
    expect(textOf((await screen.findByText('Gain since bought')).closest('a')!)).toBe('Gain since bought+4,00 €+80,0%')
    expect(textOf(screen.getByText(/^Since 20/).closest('a')!)).toBe('Since 20. nov. 2026+2,00 €+20,0%')
    expect(screen.getByText('Recently added')).toBeTruthy()
    expect(screen.getByText('Rising this month')).toBeTruthy()
    expect(screen.queryByText(/^paid/)).toBeNull()
  })

  it('helps you start when there is nothing yet', async () => {
    openApp('/', { collectionSummary: { ...summary, cards: 0 }, collection: [], valueHistory: [] })
    expect(await screen.findByText('Your fort is empty')).toBeTruthy()
  })
})

describe('Market', () => {
  it('lists risers and fallers', async () => {
    const mover = (idProduct: number, name: string, changePct: number) =>
      ({ card: card({ idProduct, name }), foil: false, fromCents: 100, toCents: 150, changePct })
    openApp('/market', {
      movers: {
        from: '2026-12-13', to: '2026-12-20', risers: [mover(1, 'Riser', 50)], fallers: [mover(2, 'Faller', -50)],
      },
    })
    expect((await screen.findAllByText('Riser')).length).toBeGreaterThan(0)
    expect(screen.getAllByText('Faller').length).toBeGreaterThan(0)
  })
})

describe('Orders', () => {
  it('leaves refunded orders out of what you spent', async () => {
    openApp('/settings/orders', { orders: [order(), order({ orderId: '9002', status: 'REFUNDED', totalCents: 9999 })] })
    expect(textOf(await screen.findByText(/orders ·/)))
      .toBe('2 orders · 5,60 € spent, of which 1,60 € shipping and fees · 1 marked refunded or never received')
  })

  it('marks an order refunded', async () => {
    const detail = { order: order(), lines: [orderLine(), orderLine({ id: 32, name: 'Sleeves', kind: 'OTHER' })] }
    const app = openApp('/settings/orders/9001', {
      order: detail,
      setOrderStatus: { ...detail, order: order({ status: 'REFUNDED', statusNote: 'fake' }) },
    })
    expect(await screen.findByText('in collection')).toBeTruthy()
    expect(screen.getByText('Other items')).toBeTruthy()
    fireEvent.change(screen.getByLabelText('Note'), { target: { value: 'fake' } })
    fireEvent.click(screen.getByRole('button', { name: 'Refunded' }))
    expect(await screen.findByText('set aside')).toBeTruthy()
    expect(app.changes()).toEqual([['setOrderStatus', '9001', 'REFUNDED', 'fake']])
  })
})

describe('Import', () => {
  const status: Status = {
    products: 3, scryfallCards: 2, orders: 1, orderLines: 2, collectionCards: 4, prices: { snapshots: 2, first: '2026-12-19', last: '2026-12-20' },
    cardsMade: '2026-12-18T10:00:00Z', tagsMade: null,
  }
  const line = {
    id: 31, idProduct: 1, name: 'Sol Ring', expansion: null, quantity: 2, foil: false, unitPriceCents: 80, purchasedAt: '2026-01-10',
  }
  const none = { lines: 0, cards: 0, preview: [] }

  it('reads order files, says what came of each, and asks whether the cards go into the collection', async () => {
    let imported = false
    const app = openApp('/settings/data', {
      status, files: [], acceptPending: { added: 1 },
      pending: () => (imported ? { lines: 1, cards: 2, preview: [line] } : none),
      importOrders: (name: string) => {
        if (name === 'photo.jpg') throw new Error("This isn't a Cardmarket order export")
        imported = true
        return { fileId: 1, added: 3, duplicates: 0, message: '3 new orders (5 articles)' }
      },
    })
    fireEvent.change(await screen.findByLabelText('Order files'), { target: { files: [new File(['OrderID;'], 'orders.csv'), new File([''], 'photo.jpg')] } })
    expect(await screen.findByText('3 new orders (5 articles)')).toBeTruthy()
    expect(screen.getByText("This isn't a Cardmarket order export")).toBeTruthy()
    expect(await screen.findByText('Add 2 cards to your collection?')).toBeTruthy()
    expect(screen.getByText('2× Sol Ring')).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Add to collection' }))
    await waitFor(() => expect(app.changes()).toEqual([['importOrders', 'orders.csv', 'OrderID;'], ['importOrders', 'photo.jpg', ''], ['acceptPending']]))
  })

  it('fetches new prices when asked, and says why the last time failed', async () => {
    const app = openApp('/settings/data', { status, updateState: { step: null, error: 'No internet' }, files: [], pending: none, update: undefined })
    expect(await screen.findByText('No internet')).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Update now' }))
    await waitFor(() => expect(app.asked('update')[0][0]).toBe('everything'))
  })
})

describe('Older prices', () => {
  it('lets you choose price guides, shows how far it is, and says what came of them', async () => {
    let state: unknown = { step: null, error: null }
    const app = openApp('/settings/data', {
      status, files: [], pending: { lines: 0, cards: 0, preview: [] }, updateState: () => state,
      importPrices: () => { state = { step: 'Reading price guides', part: 0.25 } },
    })
    fireEvent.click((await screen.findAllByRole('button', { name: 'Choose files' })).at(-1)!)
    expect(await screen.findByText('Reading price guides 25%')).toBeTruthy()
    state = { step: null, error: null, done: '95 days added.' }
    expect(await screen.findByText('95 days added.', {}, { timeout: 2000 })).toBeTruthy()
    expect(app.asked('importPrices')).toHaveLength(1)
  })
})

describe('First start', () => {
  it('fetches the cards before anything else', async () => {
    let step: string | null = null
    const app = openApp('/', { status: { products: 0 }, update: () => { step = "Getting Scryfall's cards" }, updateState: () => (step ? { step, part: 0.42 } : { step, error: null }) })
    fireEvent.click(await screen.findByRole('button', { name: 'Get the cards' }))
    expect(await screen.findByText("Getting Scryfall's cards 42%")).toBeTruthy()
    expect(app.asked('update')).toEqual([['needed']])
  })
})

describe('Backup', () => {
  const status = { products: 3, collectionCards: 4 }

  it('says what was saved, or nothing when you changed your mind', async () => {
    let copies: number | null = null
    openApp('/settings/backup', { status, saveBackup: () => ({ copies }) })
    fireEvent.click(await screen.findByRole('button', { name: 'Save a copy' }))
    await waitFor(() => expect(screen.getByRole<HTMLButtonElement>('button', { name: 'Save a copy' }).disabled).toBe(false))
    expect(screen.queryByText(/^Saved/)).toBeNull()
    copies = 12
    fireEvent.click(screen.getByRole('button', { name: 'Save a copy' }))
    expect(await screen.findByText('Saved, with 12 cards.')).toBeTruthy()
  })

  it('shows what is in a file before it takes the place of your cards', async () => {
    const app = openApp('/settings/backup', { status, openBackup: { copies: 2481, decks: 3, orders: 529 }, restoreBackup: undefined })
    fireEvent.click(await screen.findByRole('button', { name: 'Choose a file' }))
    expect(await screen.findByText(/2.481 cards, 3 decks and 529 orders/)).toBeTruthy()
    expect(screen.getByText(/replaces the 4 cards/)).toBeTruthy()
    expect(app.changes()).toEqual([])
    fireEvent.click(screen.getByRole('button', { name: 'Use this file' }))
    expect(await screen.findByText(/^Done/)).toBeTruthy()
    expect(app.changes()).toEqual([['restoreBackup']])
  })
})
