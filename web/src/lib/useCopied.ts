import { useEffect, useState } from 'react'
import { api } from '../api/client'

/** Copies text to the clipboard; copied is true for two seconds afterwards, for the button to say so. */
export function useCopied() {
  const [copied, setCopied] = useState(false)
  useEffect(() => {
    if (!copied) return
    const t = setTimeout(() => setCopied(false), 2000)
    return () => clearTimeout(t)
  }, [copied])
  const copy = async (text: string) => {
    await api.copy(text)
    setCopied(true)
  }
  return { copied, copy }
}
