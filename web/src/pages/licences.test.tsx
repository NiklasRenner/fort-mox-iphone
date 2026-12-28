// @vitest-environment jsdom
import { fireEvent, screen } from '@testing-library/react'
import { expect, it } from 'vitest'
import { credits } from '../lib/licences'
import thirdParty from '../../../THIRD-PARTY.md?raw'
import { openApp } from '../test/app'

it('shows every licence we keep, and THIRD-PARTY.md names the same ones', () => {
  const kept = Object.keys(import.meta.glob('../../../licences/*.txt', { query: '?raw' })).map((path) => path.split('/').at(-1)!.replace(/\.txt$/, '')).sort()
  expect([...new Set(credits.flatMap(({ items }) => items.flatMap((c) => c.files)))].sort()).toEqual(kept)
  for (const file of kept) expect(thirdParty).toContain(`${file}.txt`)
})

it('opens the texts of what you tap', async () => {
  openApp('/settings/licences', {})
  expect(screen.queryByText(/SIL OPEN FONT LICENSE/)).toBeNull()
  const row = (await screen.findByText('Geist')).closest('details')!
  row.open = true
  fireEvent(row, new Event('toggle'))
  expect(await screen.findByText(/SIL OPEN FONT LICENSE/)).toBeTruthy()
})
