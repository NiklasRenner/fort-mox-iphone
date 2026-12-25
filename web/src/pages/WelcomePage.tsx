import { useMutation, useQueryClient } from '@tanstack/react-query'
import { api } from '../api/client'
import { ErrorBox } from '../components/Loading'
import Legal from '../components/Legal'
import Logo from '../components/Logo'
import { Button } from '../components/ui'
import { useUpdateState } from '../lib/useUpdateState'

/** The first start: nothing works without the cards, so that comes first. */
export default function WelcomePage() {
  const qc = useQueryClient()
  const state = useUpdateState()
  const start = useMutation({ mutationFn: () => api.update('needed'), onSuccess: () => qc.invalidateQueries({ queryKey: ['update'] }) })
  const failed = start.error ?? (state?.step === null ? state.error : null)
  return (
    <main className="welcome">
      <Logo />
      <h1>Fort Mox</h1>
      <p>Your Magic cards, what they're worth, and your decks.</p>
      {state?.step ? (
        <div className="welcome-progress" role="status">
          <progress value={state.part ?? undefined} max={1} aria-label={state.step} />
          <p className="muted small">{state.step}{state.part !== null && ` ${Math.round(state.part * 100)}%`}</p>
          <p className="muted small">Keep the app open, it takes a minute or two.</p>
        </div>
      ) : (
        <>
          <p className="muted">First it needs the list of all cards and today's prices, about 100 MB.</p>
          {failed && <ErrorBox error={failed} />}
          <Button variant="primary" size="lg" disabled={start.isPending} onClick={() => start.mutate()}>{failed ? 'Try again' : 'Get the cards'}</Button>
        </>
      )}
      <Legal />
    </main>
  )
}
