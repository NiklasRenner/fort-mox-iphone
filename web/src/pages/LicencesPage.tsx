import { useState } from 'react'
import { PageHeader, Panel } from '../components/ui'
import { credits, type Credit } from '../lib/licences'

const files = import.meta.glob<string>(['../../../LICENSE', '../../../licences/*.txt'], { query: '?raw', import: 'default', eager: true })
const texts = new Map(Object.entries(files).map(([path, text]) => [path.split('/').at(-1)!.replace(/\.txt$/, ''), text]))

const own: Credit = { name: 'Fort Mox', by: 'Niklas Renner', licence: 'MIT', files: ['LICENSE'] }

/** Whose work is in the app, with the licences they ask us to show. */
export default function LicencesPage() {
  return (
    <div className="stack">
      <PageHeader title="Licences" />
      <Panel title="This app" className="flush">
        <Work credit={own} />
        <p className="muted small licence-note">The code is on <a href="https://github.com/NiklasRenner/fort-mox-iphone">GitHub</a>.</p>
      </Panel>
      {credits.map(({ title, items }) => (
        <Panel key={title} title={title} className="flush">
          {items.map((credit) => <Work key={credit.name} credit={credit} />)}
        </Panel>
      ))}
    </div>
  )
}

/** One work. Its texts are long, so they are only made when you open it. */
function Work({ credit }: { credit: Credit }) {
  const [open, setOpen] = useState(false)
  return (
    <details className="licence" onToggle={(e) => setOpen(e.currentTarget.open)}>
      <summary>
        <span>{credit.name}</span>
        <span className="muted small">{credit.by} · {credit.licence}</span>
      </summary>
      {open && credit.files.map((file) => <pre key={file}>{texts.get(file)}</pre>)}
    </details>
  )
}
