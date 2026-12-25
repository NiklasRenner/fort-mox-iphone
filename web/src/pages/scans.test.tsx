// @vitest-environment jsdom
import { fireEvent, screen, waitFor, within } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { openApp, textOf } from '../test/app'
import { card, scan, session } from '../test/data'

describe('Scan page', () => {
  it('opens the scanner with one tap, in a session of its own name if you want', async () => {
    const app = openApp('/scan', { scanSessions: [], scan: undefined, startScanSession: undefined })
    fireEvent.click(await screen.findByRole('button', { name: 'Scan cards' }))
    await waitFor(() => expect(app.changes()).toEqual([['scan']]))
    fireEvent.click(await screen.findByRole('button', { name: 'New session' }))
    fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'Gix deck' } })
    fireEvent.click(screen.getByRole('button', { name: 'Scan cards' }))
    await waitFor(() => expect(app.changes()).toEqual([['scan'], ['startScanSession', 'Gix deck'], ['scan']]))
  })

  it('shows what waits per session, and nothing to add when nothing waits', async () => {
    openApp('/scan', { scanSessions: [session({ waiting: 2, reading: 1 }), session({ id: 2, name: 'Pile', endedAt: '2026-12-01T09:00:00Z', waiting: 1 })] })
    expect(await screen.findByText('2 cards to add, 1 still being recognised')).toBeTruthy()
    expect(screen.getAllByRole('link', { name: 'Add to collection' }).map((l) => l.getAttribute('href'))).toEqual(['/scan/add?sessions=3', '/scan/add?sessions=2'])
  })

  it('offers nothing to add or delete in an empty session', async () => {
    openApp('/scan', { scanSessions: [session({ waiting: 0 })] })
    expect(await screen.findByText('0 cards to add')).toBeTruthy()
    expect(screen.queryByRole('link', { name: 'Add to collection' })).toBeNull()
    expect(screen.queryByRole('button', { name: 'Delete' })).toBeNull()
  })

  it('asks before deleting a session', async () => {
    const app = openApp('/scan', { scanSessions: [session()], deleteScanSession: undefined })
    fireEvent.click(await screen.findByRole('button', { name: 'Delete' }))
    expect(app.changes()).toEqual([])
    fireEvent.click(screen.getByRole('button', { name: 'Delete 3 cards' }))
    await waitFor(() => expect(app.changes()).toEqual([['deleteScanSession', 3]]))
  })
})

describe('Add scanned cards', () => {
  const twice = { printingId: 'same', name: 'Dark Ritual' }
  const list = [
    scan(1, { name: 'Gix' }, { canBeCommander: true }),
    scan(2, { printingId: null, name: null }),
    scan(3, twice), scan(4, twice),
    scan(5, { name: 'Sol Ring' }, { owned: 2 }),
  ]
  const answers = {
    scansToAdd: list, scanSessions: [session()], decks: [],
    search: { cards: [card()], count: 1 },
  }
  const step = async (name: RegExp) =>
    fireEvent.click(within(await screen.findByRole('list', { name: 'Steps' })).getByRole('button', { name }))

  it('goes through the steps and adds what was decided, as a deck too', async () => {
    const app = openApp('/scan/add', {
      ...answers, acceptScans: { added: 2, skipped: 2, notAdded: [], deckId: 5, deckCards: 3 },
    })
    expect(await screen.findByText('Which card?')).toBeTruthy()
    expect(screen.getByText('Scanned twice?')).toBeTruthy()
    await step(/Already owned/)
    expect(screen.getByText('You have 2 · scanned 1')).toBeTruthy()
    await step(/^\d+Add/)
    expect(textOf(screen.getByText(/into your collection/))).toBe(
      '2 cards into your collection, 1 skipped as already owned, 1 repeat removed; 1 not recognised, left for later.')
    fireEvent.click(screen.getByLabelText('Also save all 4 cards as a deck'))
    expect(screen.getByLabelText<HTMLInputElement>('Deck name').value).toBe('Gix deck')
    fireEvent.click(document.querySelector('.commander-options button')!)
    expect(screen.getByRole('button', { name: 'Remove Gix as commander' })).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Add 2 cards and save the deck' }))
    expect(textOf(await screen.findByRole('status')))
      .toBe('2 cards added to your collection, 2 skipped, 3 in the deck.')
    expect(app.changes()).toEqual([['acceptScans',
      [1, 3], [5], { newName: 'Gix deck', format: 'commander', commanders: [1] }, [4]]])
  })

  it('keeps every copy when you say so', async () => {
    const app = openApp('/scan/add', {
      ...answers, acceptScans: { added: 4, skipped: 0, notAdded: [], deckId: null, deckCards: 0 },
    })
    await step(/Fix/)
    fireEvent.click(screen.getByRole('button', { name: 'Keep all 2' }))
    await step(/Already owned/)
    fireEvent.click(screen.getByRole('button', { name: 'Add all again' }))
    await step(/^\d+Add/)
    fireEvent.click(screen.getByRole('button', { name: 'Add 4 cards' }))
    await waitFor(() => expect(app.changes()).toHaveLength(1))
    const [, add, ...rest] = app.changes()[0]
    expect([(add as number[]).toSorted(), ...rest]).toEqual([[1, 3, 4, 5], [], undefined, []])
  })

  it('fixes a scan that was not recognised, and says why a save failed', async () => {
    let refuse = true
    const app = openApp('/scan/add', {
      ...answers, updateScan: () => { if (refuse) throw new Error('Unknown card') },
      skipScan: undefined,
    })
    await step(/Fix/)
    fireEvent.change(screen.getByLabelText('Find the card'), { target: { value: 'sol ring' } })
    const found = await screen.findByTitle('Sol Ring · Commander Masters #410')
    fireEvent.click(found)
    expect(await screen.findByText('Unknown card')).toBeTruthy()
    refuse = false
    fireEvent.click(found)
    await waitFor(() => expect(screen.queryByText('Unknown card')).toBeNull())
    expect(app.changes().at(-1)).toMatchObject(
      ['updateScan', 2, { printingId: 'ring-cmm', finish: null }])
    const remove = screen.getByRole<HTMLButtonElement>('button', { name: 'Remove this scan' })
    await waitFor(() => expect(remove.disabled).toBe(false))
    fireEvent.click(remove)
    await waitFor(() => expect(app.changes().at(-1)![0]).toBe('skipScan'))
  })

  it('asks which version a scan is when the scanner could not tell', async () => {
    const version = (id: string, setCode: string, collectorNumber: string) => ({
      id, oracleId: 'o', name: 'Bear', setCode, setName: 'Set', collectorNumber, imageNormal: null, finishes: 'nonfoil,foil' })
    const bear = scan(6, { name: 'Bear', printingId: 'regular', finish: 'foil' },
      { versions: [version('regular', 'mh3', '190'), version('promo', 'pmh3', '190p')] })
    let list = [bear]
    const app = openApp('/scan/add', {
      ...answers, scansToAdd: () => list, updateScan: () => { list = [{ ...bear, versions: [] }]; },
    })
    await step(/^\d+Add/)
    expect(screen.getByText(/1 as the suggested version/)).toBeTruthy()
    await step(/Fix/)
    const [suggested, promo] = within(screen.getByRole('list', { name: 'Versions of Bear' })).getAllByRole('button')
    expect(textOf(suggested)).toContain('RegularSuggested')
    expect(textOf(promo)).toContain('Planeswalker stamp')
    fireEvent.click(suggested)
    await waitFor(() => expect(screen.queryByText('Which version?')).toBeNull())
    expect(app.changes()).toMatchObject([['updateScan', 6, { printingId: 'regular', finish: 'foil', versionPicked: true }]])
  })

  it('changes a finish', async () => {
    const app = openApp('/scan/add', { ...answers, updateScan: undefined })
    await step(/Finishes/)
    fireEvent.click(screen.getAllByRole('button', { name: 'Foil' })[0])
    await waitFor(() => expect(app.changes()).toMatchObject(
      [['updateScan', 1, { printingId: 'printing-1', finish: 'foil' }]]))
  })

})
