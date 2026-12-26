import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { api } from '../api/client'
import { ErrorBox } from '../components/Loading'
import OrderImport from '../components/OrderImport'
import { Button, PageHeader, Panel } from '../components/ui'
import { count, date } from '../lib/format'
import { useUpdateState } from '../lib/useUpdateState'

/** What the phone knows, how fresh it is, and orders to add. */
export default function DataPage() {
  const qc = useQueryClient()
  const status = useQuery({ queryKey: ['status'], queryFn: api.status }).data
  const files = useQuery({ queryKey: ['files'], queryFn: api.files })
  const state = useUpdateState()
  const running = !!state?.step
  const update = useMutation({ mutationFn: api.update, onSuccess: () => qc.invalidateQueries({ queryKey: ['update'] }) })
  const guides = useMutation({ mutationFn: api.importPrices, onSuccess: () => qc.invalidateQueries({ queryKey: ['update'] }) })
  const failed = guides.error ?? update.error ?? (state?.step === null ? state.error : null)

  return (
    <div className="stack">
      <PageHeader title="Orders and prices" />
      <OrderImport />
      <Panel title="Older prices" actions={
        <Button variant="primary" disabled={running || guides.isPending} onClick={() => guides.mutate()}>Choose files</Button>}>
        <p className="muted small panel-intro">Cardmarket price guides you kept, as they are or in a zip. Days already there are skipped.</p>
        {state?.step === null && state.done && <div className="notice ok">{state.done}</div>}
        {failed && <ErrorBox error={failed} />}
      </Panel>
      <Panel title="Cards and prices" actions={
        <Button disabled={running || update.isPending} onClick={() => update.mutate('everything')}>{running ? 'Updating…' : 'Update now'}</Button>}>
        <p className="muted small panel-intro">Happens by itself: prices every day, new cards every week.</p>
        {status && (
          <dl className="facts">
            <dt>Prices of</dt><dd>{status.prices.last ? date(status.prices.last) : 'none yet'}</dd>
            <dt>Prices since</dt><dd>{status.prices.first ? date(status.prices.first) : 'none yet'}</dd>
            <dt>Cards of</dt><dd>{status.cardsMade ? date(status.cardsMade) : 'none yet'}</dd>
            <dt>Known</dt><dd>{count(status.scryfallCards)} printings · {count(status.products)} Cardmarket listings</dd>
            <dt>Yours</dt><dd>{count(status.collectionCards)} cards · {count(status.orders)} orders</dd>
          </dl>
        )}
      </Panel>
      {!!files.data?.length && (
        <Panel title="Imported files" count={files.data.length}>
          <ul className="results">
            {files.data.map((f) => (
              <li key={f.id}>
                <span className="ellipsis">{f.fileName}</span>
                <span className="muted small">{date(f.importedAt)} · {f.summary}</span>
              </li>
            ))}
          </ul>
        </Panel>
      )}
    </div>
  )
}
