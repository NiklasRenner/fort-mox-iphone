import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { cleanup, render, screen } from '@testing-library/react'
import { MemoryRouter, useLocation } from 'react-router'
import { afterEach, vi } from 'vitest'
import { api } from '../api/client'
import App from '../App'

type Name = Exclude<keyof typeof api, 'scanImageUrl'>
/** What the phone answers, by the api function's name. A function is called with what the page asked. */
export type Answers = Partial<Record<Name, unknown>>

afterEach(() => {
  cleanup()
  localStorage.clear()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

/** An answer that is an error, with its message for the person. */
export const refusal = (message: string) => () => { throw new Error(message) }

const CHANGES = /^(accept|add|change|create|decline|delete|end|import|pin|restore|save|scan$|set|skip|start|update(?!State))/

/** Opens the whole app at an address, on made-up answers, on a wide or a phone screen. A question without an answer fails. */
export function openApp(address: string, answers: Answers, { phone = false } = {}) {
  const asked: [Name, ...unknown[]][] = []
  const known: Answers = { status: { products: 3 }, updateState: { step: null, error: null }, cardTags: [], ...answers }
  for (const name of Object.keys(api) as (keyof typeof api)[]) {
    if (name === 'scanImageUrl') continue
    vi.spyOn(api as Record<string, (...args: unknown[]) => unknown>, name).mockImplementation(async (...args: unknown[]) => {
      asked.push([name, ...args])
      if (!(name in known)) throw new Error(`no answer for ${name}`)
      const answer = known[name]
      return typeof answer === 'function' ? answer(...args) : answer
    })
  }
  const scrolls: number[] = []
  Element.prototype.scrollTo = ((_x: number, y: number) => { scrolls.push(y) }) as Element['scrollTo']
  vi.stubGlobal('matchMedia', (query: string) => ({
    matches: phone && query.includes('max-width'), media: query, addEventListener() {}, removeEventListener() {},
  }))
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <MemoryRouter initialEntries={[address]}>
        <App />
        <Address />
      </MemoryRouter>
    </QueryClientProvider>,
  )
  return {
    /** what a function was called with, oldest first */
    asked: (name: Name) => asked.filter(([n]) => n === name).map(([, ...args]) => args),
    /** every call that changes something: [name, ...what it was called with] */
    changes: () => asked.filter(([name]) => CHANGES.test(name)),
    /** where the page was told to scroll to, oldest first */
    scrolls,
    /** where the app is now */
    address: () => screen.getByTestId('address').textContent,
  }
}

function Address() {
  const { pathname, search } = useLocation()
  return <i data-testid="address">{pathname + search}</i>
}

/** An element's text with every kind of space made plain. */
export const textOf = (el: Element) => (el.textContent ?? '').replace(/\s+/g, ' ').trim()
