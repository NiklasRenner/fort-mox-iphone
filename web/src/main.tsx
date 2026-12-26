import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { BrowserRouter } from 'react-router'
import App from './App'
import { connectDatabase } from './phone/db'
import { iphone, connectShell } from './phone/shell'
import './styles.css'

const shell = iphone() ?? (await import('./phone/devShell')).devShell
connectDatabase(shell)
connectShell(shell)

const queryClient = new QueryClient({
  defaultOptions: { queries: { staleTime: 60_000, refetchOnWindowFocus: false, retry: 1 } },
})

// a page outside this web page changed something (App/Shell.swift)
addEventListener('changed', () => { void queryClient.invalidateQueries() })

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <BrowserRouter>
        <App />
      </BrowserRouter>
    </QueryClientProvider>
  </StrictMode>,
)
