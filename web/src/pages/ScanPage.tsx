import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Link } from 'react-router'
import { api } from '../api/client'
import type { ScanSession } from '../api/types'
import PageArt from '../components/PageArt'
import { Button, ButtonLink, PageHeader, Panel } from '../components/ui'
import { dayTime, plural } from '../lib/format'
import { SCAN_ART } from '../lib/pageArt'
import { useTask } from '../lib/useTask'

/**
 * Scan: one box for the scan session (a deck, say): start one (with a name), continue the open one, or end it. Start
 * and Continue open the camera. Scanned cards then wait under Add scanned cards.
 */
export default function ScanPage() {
  const waiting = useQuery({ queryKey: ['scans-to-add'], queryFn: api.scansToAdd }).data?.length ?? 0
  return (
    <div className="stack scan-hub">
      <PageArt {...SCAN_ART} tall />
      <PageHeader title="Scan" subtitle="Scan a pile of cards, then add them to your collection." />
      <SessionBox />
      <Panel title={waiting ? `${plural(waiting, 'card')} waiting` : 'No cards waiting'} tone="box"
             actions={<ButtonLink to="/scan/add">Add scanned cards</ButtonLink>}>
        <p className="muted small">Scanned cards wait here until you add them to your collection or a deck.</p>
      </Panel>
    </div>
  )
}

function SessionBox() {
  const qc = useQueryClient()
  const q = useQuery({ queryKey: ['scan-session'], queryFn: api.currentScanSession })
  const [naming, setNaming] = useState(false)
  const [name, setName] = useState('')
  const [ended, setEnded] = useState<ScanSession | null>(null)
  const { busy, error, run: runTask } = useTask()
  const session = q.data ?? null

  const run = (change: () => Promise<unknown>) => void runTask(async () => {
    await change()
    for (const key of ['scan-sessions', 'scans-to-add']) void qc.invalidateQueries({ queryKey: [key] })
    await qc.invalidateQueries({ queryKey: ['scan-session'] })
  })
  const start = () => run(async () => {
    await api.startScanSession(name.trim() || undefined)
    setName('')
    setNaming(false)
    setEnded(null)
    await api.scan()
  })
  const end = () => session && run(async () => setEnded(await api.endScanSession(session.id)))

  if (q.isPending) return <Panel title="Scan session" tone="box"><p className="muted">…</p></Panel>
  return (
    <Panel title={session && !naming ? session.name : naming ? 'New session' : 'Scan session'} tone="box">
      {session && !naming && (
        <>
          <p className="muted small">{plural(session.scanned, 'card')} · started {dayTime(session.startedAt)}</p>
          <div className="scan-session-actions">
            <Button variant="primary" size="lg" disabled={busy} onClick={() => run(api.scan)}>Continue</Button>
            <Button size="lg" disabled={busy} onClick={end}>End session</Button>
            <Button variant="ghost" disabled={busy} onClick={() => setNaming(true)}>New session</Button>
          </div>
        </>
      )}
      {naming && (
        <form className="scan-session-name" onSubmit={(e) => { e.preventDefault(); start() }}>
          <label className="field">
            <span className="field-label">Name</span>
            {/* the one thing to do here */}
            {/* eslint-disable-next-line jsx-a11y/no-autofocus */}
            <input autoFocus value={name} placeholder="e.g. Gix deck" enterKeyHint="go" onChange={(e) => setName(e.target.value)} />
          </label>
          <div className="scan-session-actions">
            <Button type="submit" variant="primary" size="lg" disabled={busy}>Start scanning</Button>
            <Button variant="ghost" disabled={busy} onClick={() => setNaming(false)}>Cancel</Button>
          </div>
          {session && <p className="muted small">“{session.name}” is ended first.</p>}
        </form>
      )}
      {!session && !naming && (
        <>
          {ended
            ? <p className="small">Ended “{ended.name}” ({plural(ended.scanned, 'card')}).{ended.scanned > 0 && <> <Link to={`/scan/add?sessions=${ended.id}`}>Add its cards</Link></>}</p>
            : <p className="muted small">One session per deck or pile, so they can be added one at a time.</p>}
          <div className="scan-session-actions">
            <Button variant="primary" size="lg" onClick={() => setNaming(true)}>Start session</Button>
          </div>
        </>
      )}
      {error && <p className="down small">{error}</p>}
    </Panel>
  )
}
