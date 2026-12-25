import { useRef, useState } from 'react'
import { errorText } from './errors'

/** Runs one thing at a time for a few buttons: busy while it runs (another press then does nothing), and what went wrong if it failed. */
export function useTask() {
  const running = useRef(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  async function run(task: () => Promise<unknown>) {
    if (running.current) return
    running.current = true
    setBusy(true)
    setError(null)
    try {
      await task()
    } catch (e) {
      setError(errorText(e))
    } finally {
      running.current = false
      setBusy(false)
    }
  }
  return { busy, error, run, clearError: () => setError(null) }
}
