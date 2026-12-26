/** The shell when the screens run in a browser on a computer (npm run dev): the same database code, but no camera or files. */
import type { Shell } from './shell'

const post = async (path: string, body: string) => {
  const answer = await fetch(path, { method: 'POST', body })
  const text = await answer.text()
  if (!answer.ok) throw new Error(text)
  return text
}
const notHere = () => Promise.reject(new Error('Only in the iPhone app'))

export const devShell: Shell = {
  query: (request) => post('/db/query', request),
  change: (request) => post('/db/change', request),
  updateState: () => Promise.resolve({ step: null, error: null }),
  update: notHere,
  importPrices: notHere,
  scan: notHere,
  saveBackup: notHere,
  openBackup: notHere,
  restoreBackup: notHere,
  copy: (text) => navigator.clipboard.writeText(text),
}
