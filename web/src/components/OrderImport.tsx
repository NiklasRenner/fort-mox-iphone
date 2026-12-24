import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useRef } from 'react'
import { api } from '../api/client'
import type { Imported } from '../api/types'
import { money, plural } from '../lib/format'
import { ErrorBox } from './Loading'
import { Badge, Button, Panel } from './ui'

interface Read { name: string; result?: Imported; error?: string }

/** Cardmarket's order exports, and then the question whether those cards go into the collection. */
export default function OrderImport() {
  const qc = useQueryClient()
  const input = useRef<HTMLInputElement>(null)
  const read = useMutation({
    mutationFn: async (files: File[]) => {
      const out: Read[] = []
      for (const f of files) {
        try {
          out.push({ name: f.name, result: await api.importOrders(f.name, await f.text()) })
        } catch (e) {
          out.push({ name: f.name, error: e instanceof Error ? e.message : String(e) })
        }
      }
      return out
    },
    onSuccess: () => qc.invalidateQueries(),
  })
  return (
    <>
      <Panel title="Orders from Cardmarket" actions={
        <Button variant="primary" disabled={read.isPending} onClick={() => input.current?.click()}>{read.isPending ? 'Reading…' : 'Choose files'}</Button>}>
        <p className="muted small panel-intro">On Cardmarket: My Account, Statistics, Export, then save the CSV on this phone. Orders you
          already imported are never counted twice.</p>
        {/* every type: iPhones don't always know a .csv for what it is */}
        <input ref={input} type="file" multiple hidden aria-label="Order files" onChange={(e) => {
          const files = [...e.target.files ?? []]
          e.target.value = ''
          if (files.length) read.mutate(files)
        }} />
        {read.data && (
          <ul className="results">
            {read.data.map((r, i) => (
              <li key={i}>
                <Badge tone={r.error ? 'down' : r.result!.added ? 'up' : 'neutral'}>{r.error ? 'Failed' : r.result!.added ? 'Imported' : 'Already had it'}</Badge>
                <span className="ellipsis">{r.name}</span>
                <span className="muted small">{r.error ?? r.result!.message}</span>
              </li>
            ))}
          </ul>
        )}
      </Panel>
      {!read.isPending && <PendingCards />}
    </>
  )
}

/** Bought cards nobody decided about yet. */
function PendingCards() {
  const qc = useQueryClient()
  const pending = useQuery({ queryKey: ['pending'], queryFn: () => api.pending() })
  const after = { onSuccess: () => qc.invalidateQueries() }
  const accept = useMutation({ mutationFn: () => api.acceptPending(), ...after })
  const decline = useMutation({ mutationFn: () => api.declinePending(), ...after })
  const p = pending.data
  if (!p || p.lines === 0) {
    return accept.data ? <div className="notice ok">Added {plural(accept.data.added, 'order line')} to your collection.</div> : null
  }
  const value = p.preview.reduce((s, l) => s + l.unitPriceCents * l.quantity, 0)
  return (
    <Panel tone="attention" title={`Add ${plural(p.cards, 'card')} to your collection?`}>
      <p className="muted">{plural(p.lines, 'order line')} from your imported orders {p.lines === 1 ? "isn't" : "aren't"} in your collection yet.
        Sealed products, accessories and non-Magic cards are left out.</p>
      <div className="pending-preview">
        {p.preview.slice(0, 12).map((l) => <Badge key={l.id}>{l.quantity}× {l.name}{l.foil ? ' ✦' : ''}</Badge>)}
        {p.lines > 12 && <span className="muted small">and {p.lines - 12} more{p.preview.length === p.lines ? ` (${money(value)})` : ''}</span>}
      </div>
      {(accept.error || decline.error) && <ErrorBox error={accept.error ?? decline.error} />}
      <div className="toolbar">
        <Button variant="primary" disabled={accept.isPending} onClick={() => accept.mutate()}>Add to collection</Button>
        <Button variant="ghost" disabled={decline.isPending} onClick={() => decline.mutate()}>Don't add these</Button>
      </div>
    </Panel>
  )
}
