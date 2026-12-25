import { useMutation, useQueryClient } from '@tanstack/react-query'
import { api } from '../api/client'
import { dayTime, plural } from '../lib/format'
import { ErrorBox } from './Loading'
import { Button } from './ui'

/** Choose a backup file, see what is in it, then put it in place of what the phone has. */
export default function RestoreBackup({ replaces }: { replaces: number }) {
  const qc = useQueryClient()
  const open = useMutation({ mutationFn: () => api.openBackup() })
  const restore = useMutation({
    mutationFn: () => api.restoreBackup(),
    onSuccess: () => {
      open.reset()
      return qc.invalidateQueries()
    },
  })
  const found = open.data?.copies != null ? open.data : null
  return (
    <>
      {(open.error || restore.error) && <ErrorBox error={open.error ?? restore.error} />}
      {found ? (
        <>
          <p>This file holds {plural(found.copies!, 'card')}, {plural(found.decks ?? 0, 'deck')} and {plural(found.orders ?? 0, 'order')}
            {found.savedAt && <>, saved {dayTime(found.savedAt)}</>}.</p>
          {replaces > 0 && <p className="small">It replaces the {plural(replaces, 'card')} on this phone. A copy of those is kept in the Files app, under Fort Mox.</p>}
          <div className="toolbar">
            <Button variant="primary" disabled={restore.isPending} onClick={() => restore.mutate()}>{restore.isPending ? 'Opening…' : 'Use this file'}</Button>
            <Button variant="ghost" disabled={restore.isPending} onClick={() => open.reset()}>Cancel</Button>
          </div>
        </>
      ) : (
        <div className="toolbar">
          <Button disabled={open.isPending} onClick={() => open.mutate()}>Choose a file</Button>
          {restore.isSuccess && <span className="up small" role="status">Done.</span>}
        </div>
      )}
    </>
  )
}
