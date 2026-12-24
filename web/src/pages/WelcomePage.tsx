import { useMutation, useQueryClient } from '@tanstack/react-query'
import { api } from '../api/client'
import { ErrorBox } from '../components/Loading'
import Logo from '../components/Logo'
import { Button } from '../components/ui'
import { useUpdateState } from '../lib/useUpdateState'

/** The first start: nothing works without the cards, so that comes first. */
export default function WelcomePage() {
  const qc = useQueryClient()
  const state = useUpdateState()
  const start = useMutation({ mutationFn: () => api.update('needed'), onSuccess: () => qc.invalidateQueries({ queryKey: ['update'] }) })
  const failed = start.error ?? state?.error
  return (
    <main className="welcome">
      <Logo />
      <h1>Fort Mox</h1>
      <p>Your Magic cards, what they're worth, and your decks. Everything stays on this phone.</p>
      {state?.step ? (
        <div className="welcome-progress" role="status">
          <progress value={state.part ?? undefined} max={1} aria-label={state.step} />
          <p className="muted small">{state.step}{state.part !== null && ` ${Math.round(state.part * 100)}%`}</p>
          <p className="muted small">Keep the app open; this takes a minute or two and only happens once.</p>
        </div>
      ) : (
        <>
          <p className="muted">First the phone fetches every card from Scryfall and today's prices from Cardmarket, about 100 MB. Best on Wi-Fi.</p>
          {failed && <ErrorBox error={failed} />}
          <Button variant="primary" size="lg" disabled={start.isPending} onClick={() => start.mutate()}>{failed ? 'Try again' : 'Get the cards'}</Button>
        </>
      )}
    </main>
  )
}
