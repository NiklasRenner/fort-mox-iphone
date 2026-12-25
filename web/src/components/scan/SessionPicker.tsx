import { Button, Panel } from '../ui'
import { plural } from '../../lib/format'
import type { SessionGroup } from '../../lib/scanImport'

/**
 * Which scan sessions to work on: one (a deck at a time) or several together. Only sessions with cards still waiting
 * are offered, oldest first.
 */
export default function SessionPicker({ groups, selected, onChange }: {
  groups: SessionGroup[]; selected: string[]; onChange: (keys: string[]) => void
}) {
  const toggle = (k: string) => onChange(selected.includes(k) ? selected.filter((x) => x !== k) : [...selected, k])
  const all = selected.length === groups.length
  return (
    <Panel title="Which cards?" actions={groups.length > 1 &&
      <Button size="sm" variant="ghost" onClick={() => onChange(all ? [groups[0].key] : groups.map((g) => g.key))}>
        {all ? 'Just the first' : 'Select all'}
      </Button>}>
      <div className="scan-sessions">
        {groups.map((g) => (
          <div key={g.key} className={`scan-session ${selected.includes(g.key) ? 'on' : ''}`}>
            <label className="scan-session-pick">
              <input type="checkbox" checked={selected.includes(g.key)} onChange={() => toggle(g.key)} />
              <span className="grow">
                <span className="scan-session-name">{g.session?.name ?? 'Earlier scans'}</span>
                <span className="muted small">
                  {plural(g.entries.length, 'card')}
                </span>
              </span>
            </label>
          </div>
        ))}
      </div>
    </Panel>
  )
}
