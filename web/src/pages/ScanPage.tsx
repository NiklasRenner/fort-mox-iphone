import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { api } from '../api/client'
import type { ScanSession } from '../api/types'
import { ErrorBox, Loading } from '../components/Loading'
import PageArt from '../components/PageArt'
import DeleteSession from '../components/scan/DeleteSession'
import { Button, ButtonLink, PageHeader, Panel } from '../components/ui'
import { plural } from '../lib/format'
import { SCAN_ART } from '../lib/pageArt'
import { useTask } from '../lib/useTask'

/**
 * Opens the scanner, and shows what was scanned but not added yet, per session (a deck or a pile). Scanning goes on in the
 * open session; without one, the first card scanned starts it, and adding its cards ends it.
 */
export default function ScanPage() {
  const qc = useQueryClient()
  const q = useQuery({
    queryKey: ['scan-sessions'], queryFn: api.scanSessions,
    refetchInterval: ({ state }) => (state.data?.some((s) => s.reading > 0) ? 1000 : false),
  })
  const { busy, error, run } = useTask()
  const [naming, setNaming] = useState(false)
  const [name, setName] = useState('')
  if (q.isPending) return <Loading />
  if (q.error) return <ErrorBox error={q.error} />

  const open = q.data.find((s) => !s.endedAt)
  const earlier = q.data.filter((s) => s.endedAt)
  const refresh = () => Promise.all(['scan-sessions', 'scans-to-add'].map((key) => qc.invalidateQueries({ queryKey: [key] })))
  const scan = () => run(async () => {
    try {
      await api.scan()
    } finally {
      await refresh()
    }
  })
  const start = () => run(async () => {
    await api.startScanSession(name)
    setNaming(false)
    setName('')
    try {
      await api.scan()
    } finally {
      await refresh()
    }
  })

  return (
    <div className="stack scan-hub">
      <PageArt {...SCAN_ART} tall />
      <PageHeader title="Scan" />
      {naming ? (
        <Panel title="New session" tone="box">
          <form className="scan-session-name" onSubmit={(e) => { e.preventDefault(); void start() }}>
            <label className="field">
              <span className="field-label">Name</span>
              {/* the one thing to do here */}
              {/* eslint-disable-next-line jsx-a11y/no-autofocus */}
              <input autoFocus value={name} placeholder="Gix deck" enterKeyHint="go" onChange={(e) => setName(e.target.value)} />
            </label>
            <div className="scan-session-actions">
              <Button type="submit" variant="primary" size="lg" disabled={busy}>Scan cards</Button>
              <Button variant="ghost" disabled={busy} onClick={() => setNaming(false)}>Cancel</Button>
            </div>
          </form>
        </Panel>
      ) : (
        <Panel title={open?.name} tone="box">
          {open && <Waiting session={open} />}
          <div className="scan-session-actions">
            <Button variant="primary" size="lg" disabled={busy} onClick={() => void scan()}>Scan cards</Button>
            {open && open.waiting > 0 && <ButtonLink to={`/scan/add?sessions=${open.id}`} size="lg">Add to collection</ButtonLink>}
            <Button variant="ghost" disabled={busy} onClick={() => setNaming(true)}>New session</Button>
            {open && open.waiting + open.reading > 0 && <DeleteSession session={open} onDeleted={refresh} />}
          </div>
        </Panel>
      )}
      {error && <ErrorBox error={error} />}
      {earlier.map((s) => (
        <Panel key={s.id} title={s.name} tone="box" actions={s.waiting > 0 && <ButtonLink to={`/scan/add?sessions=${s.id}`}>Add to collection</ButtonLink>}>
          <Waiting session={s} />
          <DeleteSession session={s} onDeleted={refresh} />
        </Panel>
      ))}
    </div>
  )
}

function Waiting({ session: { waiting, reading } }: { session: ScanSession }) {
  return (
    <p className="muted small">
      {waiting > 0 || !reading ? `${plural(waiting, 'card')} to add` : null}{waiting > 0 && reading > 0 && ', '}
      {reading > 0 && `${reading} still being recognised`}
    </p>
  )
}
