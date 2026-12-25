import { useState } from 'react'
import { api } from '../../api/client'
import type { ScanSession } from '../../api/types'
import { plural } from '../../lib/format'
import { useTask } from '../../lib/useTask'
import { Button } from '../ui'

/** Two steps, no browser dialog: Delete, then "Delete 3 cards" to confirm. */
export default function DeleteSession({ session: { id, waiting, reading }, onDeleted }: { session: ScanSession; onDeleted: () => Promise<unknown> }) {
  const [asking, setAsking] = useState(false)
  const { busy, error, run } = useTask()
  const remove = () => run(async () => {
    await api.deleteScanSession(id)
    await onDeleted()
  })
  if (!asking) return <Button variant="ghost" onClick={() => setAsking(true)}>Delete</Button>
  return (
    <span className="scan-session-delete">
      {error && <span className="small error-text">{error}</span>}
      <Button variant="ghost" disabled={busy} onClick={() => setAsking(false)}>Keep</Button>
      <Button variant="danger" disabled={busy} onClick={() => void remove()}>
        {busy ? 'Deleting…' : `Delete ${plural(waiting + reading, 'card')}`}
      </Button>
    </span>
  )
}
