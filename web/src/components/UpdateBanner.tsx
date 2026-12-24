import { useQueryClient } from '@tanstack/react-query'
import { useEffect, useRef } from 'react'
import { useUpdateState } from '../lib/useUpdateState'

/** Says that new cards and prices are on their way. The pages keep working; when it's done they show the new data. */
export default function UpdateBanner() {
  const qc = useQueryClient()
  const update = useUpdateState()
  const busy = !!update?.step
  const wasBusy = useRef(false)
  useEffect(() => {
    if (wasBusy.current && !busy) void qc.invalidateQueries({ predicate: (q) => q.queryKey[0] !== 'update' })
    wasBusy.current = busy
  }, [busy, qc])

  if (!update?.step) return null
  return (
    <div className="update-banner" role="status">
      <span className="spinner" aria-hidden /> {update.step}{update.part !== null && ` ${Math.round(update.part * 100)}%`}
    </div>
  )
}
