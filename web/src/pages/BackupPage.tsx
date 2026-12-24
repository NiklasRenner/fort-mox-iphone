import { useMutation, useQuery } from '@tanstack/react-query'
import { api } from '../api/client'
import { ErrorBox } from '../components/Loading'
import RestoreBackup from '../components/RestoreBackup'
import { Button, PageHeader, Panel } from '../components/ui'
import { plural } from '../lib/format'

/** Your data in one file: save a copy, or go back to one. */
export default function BackupPage() {
  const status = useQuery({ queryKey: ['status'], queryFn: api.status })
  const save = useMutation({ mutationFn: () => api.saveBackup() })
  return (
    <div className="stack">
      <PageHeader title="Backup" subtitle="Your cards, orders, decks and their price history live only on this phone. A backup is one file with all of it." />
      <Panel title="Save a backup" actions={<Button variant="primary" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save a copy'}</Button>}>
        <p className="muted small">Keep it in iCloud Drive or send it to your computer. It holds what you paid, so don't share it.</p>
        <p className="muted small">The app also keeps a copy of each of the last 7 days you used it, in the Files app under Fort Mox, Backups.
          Those are lost with the phone.</p>
        {save.error && <ErrorBox error={save.error} />}
        {save.data?.copies != null && <p className="up small" role="status">Saved, with {plural(save.data.copies, 'card')}.</p>}
      </Panel>
      <Panel title="Go back to a backup">
        <RestoreBackup replaces={status.data?.collectionCards ?? 0} />
      </Panel>
    </div>
  )
}
