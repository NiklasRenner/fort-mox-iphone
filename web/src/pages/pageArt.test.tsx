// @vitest-environment jsdom
import { fireEvent, screen, waitFor } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { openApp } from '../test/app'

describe('Page art', () => {
  // jsdom loads no pictures: say each one has loaded
  beforeEach(() => vi.stubGlobal('Image', class { onload: (() => void) | null = null; set src(_: string) { setTimeout(() => this.onload?.()) } }))

  it('names the artist, on a tap', async () => {
    openApp('/settings/orders', { orders: [] })
    const brush = await screen.findByRole('button', { name: 'Art: Dan Murayama Scott. © Wizards of the Coast' })
    fireEvent.click(brush)
    expect(brush.className).toContain('open')
    fireEvent.pointerDown(document.body)
    await waitFor(() => expect(brush.className).not.toContain('open'))
  })
})
