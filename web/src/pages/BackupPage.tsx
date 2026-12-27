import { useMutation, useQuery } from '@tanstack/react-query'
import { api } from '../api/client'
import { ErrorBox } from '../components/Loading'
import RestoreBackup from '../components/RestoreBackup'
import { Button, PageHeader, Panel } from '../components/ui'
import { plural } from '../lib/format'
import { inApp, theShell } from '../phone/shell'

/** Your data in one file: save a copy, or go back to one. */
export default function BackupPage() {
  const status = useQuery({ queryKey: ['status'], queryFn: api.status })
  const save = useMutation({ mutationFn: () => api.saveBackup() })
  return (
    <div className="stack">
      <PageHeader title="Backup" />
      {inApp() && <Panel title="Cloud backup" actions={<Button onClick={() => void theShell().open!('/cloud')}>Open</Button>}>
        <p className="muted small">Keeps your cards, lists and decks the same on all your phones, in a git repository of your own.</p>
      </Panel>}
      <Panel title="Save a backup" actions={<Button variant="primary" disabled={save.isPending} onClick={() => save.mutate()}>{save.isPending ? 'Saving…' : 'Save a copy'}</Button>}>
        <p className="muted small">Your cards, orders and decks are only on this phone. Keep a copy somewhere else, such as iCloud Drive. It
          shows what you paid, so don't share it.</p>
        <p className="muted small">Copies of the last 7 days are in the Files app, under Fort Mox.</p>
        {save.error && <ErrorBox error={save.error} />}
        {save.data?.copies != null && <p className="up small" role="status">Saved, with {plural(save.data.copies, 'card')}.</p>}
      </Panel>
      <Panel title="Go back to a backup">
        <RestoreBackup replaces={status.data?.collectionCards ?? 0} />
      </Panel>
    </div>
  )
}
