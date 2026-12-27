import { useState } from 'react'
import { api } from '../../api/client'
import type { Finish, ScanCard, ScanToAdd } from '../../api/types'
import CardImage from '../CardImage'
import ScanPicker from '../ScanPicker'
import { Badge, Button, Segmented } from '../ui'
import Photo from './Photo'
import type { RepeatChoice, RepeatGroup } from '../../lib/scanImport'
import { finishesToPick, finishName } from '../../lib/finish'
import { cardOf, stampOf } from '../../lib/scanLabel'
import { useTask } from '../../lib/useTask'

/** A scan that wasn't recognised (or can't be added as it is): the photo, big enough to see, and the card search. */
export function FixRow({ entry, onChanged }: { entry: ScanToAdd; onChanged: () => void }) {
  const { busy, error, save, remove } = useSaveScan(entry, onChanged)
  const card = cardOfScan(entry)
  return (
    <li className="live-row needs fix-row">
      <Photo of={entry.photo} className="fix-photo" />
      <div className="grow">
        <div>{card ? card.name : 'Not recognised'}</div>
        {card && <div className="muted small">{card.setCode.toUpperCase()} #{card.collectorNumber}</div>}
        {entry.problem && entry.problem !== 'Pick the card' && <div className="live-tags"><Badge tone="down">{entry.problem}</Badge></div>}
        {error && <div className="down small">{error}</div>}
        <ScanPicker current={card} onPick={(c) => void save(c.id, null)} />
        <div className="scan-row-actions">
          <Button size="sm" variant="ghost" disabled={busy} onClick={() => void remove()}>Remove this scan</Button>
        </div>
      </div>
    </li>
  )
}

/** The scanner knows the card but not which version (regular or stamped promo, or a reprint): the photo and the choices. */
export function VersionRow({ entry, onChanged }: { entry: ScanToAdd; onChanged: () => void }) {
  const { busy, error, pickVersion } = useSaveScan(entry, onChanged)
  return (
    <li className="live-row needs fix-row">
      <Photo of={entry.photo} className="fix-photo" />
      <div className="grow">
        <div>{entry.photo.name}</div>
        {error && <div className="down small">{error}</div>}
        <ul className="version-options" aria-label={`Versions of ${entry.photo.name}`}>
          {entry.versions.map((c, i) => (
            <li key={c.id}>
              <button type="button" disabled={busy} title={`${c.name} · ${c.setName} #${c.collectorNumber}`}
                      onClick={() => void pickVersion(c.id)}>
                <CardImage card={{ name: c.name, imageNormal: c.imageNormal, setName: c.setName }} />
                <span className="small">{c.setCode.toUpperCase()} #{c.collectorNumber}</span>
                <span className="small muted">{stampOf(c) ?? 'Regular'}</span>
                {i === 0 && <Badge>Suggested</Badge>}
              </button>
            </li>
          ))}
        </ul>
      </div>
    </li>
  )
}

/** One card read several times in a row: its photos, and keep one or all. */
export function RepeatRow({ group, value, onChange }: { group: RepeatGroup; value: RepeatChoice; onChange: (v: RepeatChoice) => void }) {
  const first = group.entries[0]
  const n = group.entries.length
  return (
    <li className="live-row">
      <CardImage card={cardOf(first)} className="live-card" />
      <div className="grow">
        <div>{first.photo.name}</div>
        <div className="muted small">{first.photo.setCode?.toUpperCase()} #{first.photo.collectorNumber} · scanned {n} times in a row</div>
        <div className="repeat-photos">
          {group.entries.map((e) => (
            <Photo key={e.photo.id} of={e.photo} />
          ))}
        </div>
        <div className="live-finish">
          <Segmented label={`${first.photo.name}: how many`} value={value}
                     options={[['one', 'Keep 1'], ['all', `Keep all ${n}`]] as const} onChange={onChange} />
        </div>
      </div>
    </li>
  )
}

/** A recognised card: its finish, and a way to change the card if it's the wrong one. */
export function FinishRow({ entry, onChanged }: { entry: ScanToAdd; onChanged: () => void }) {
  const { busy, error, save, remove } = useSaveScan(entry, onChanged)
  const [picking, setPicking] = useState(false)
  const card = cardOfScan(entry)
  if (!card) return null
  const finishes = finishesToPick(card?.finishes)
  return (
    <li className="live-row finish-row">
      <CardImage card={card} className="live-card" />
      <div className="grow">
        <div className="finish-row-head">
          <span className="grow">
            <span>{card.name}</span>
            <span className="muted small"> · {card.setCode.toUpperCase()} #{card.collectorNumber}</span>
          </span>
          <Button size="sm" variant="ghost" onClick={() => setPicking(!picking)}>{picking ? 'Close' : 'Wrong card?'}</Button>
        </div>
        <div className="live-finish">
          {finishes.length > 1
            ? <Segmented label={`${card.name}: finish`} value={entry.finish ?? finishes[0]}
                         options={finishes.map((f) => [f, finishName[f]] as const)}
                         onChange={(f) => { if (!busy && f !== entry.finish) void save(card.id, f) }} />
            : <span className="small muted">{finishName[finishes[0]]} only</span>}
        </div>
        {error && <div className="down small">{error}</div>}
        {picking && (
          <>
            <ScanPicker current={card} onPick={(c) => { setPicking(false); void save(c.id, null) }} />
            <div className="scan-row-actions">
              <Photo of={entry.photo}>Photo</Photo>
              <Button size="sm" variant="ghost" disabled={busy} onClick={() => void remove()}>Remove this scan</Button>
            </div>
          </>
        )}
      </div>
    </li>
  )
}

/** Saves a scan's card and finish; finish null means the printing's default (foil-only: foil). */
function useSaveScan(entry: ScanToAdd, onChanged: () => void) {
  const { busy, error, run } = useTask()
  const change = (f: () => Promise<unknown>) => run(async () => {
    await f()
    onChanged()
  })
  const save = (printingId: string, finish: Finish | null) =>
    change(() => api.updateScan(entry.photo.id, { printingId, finish }))
  /** the finish is kept when it's the suggested version, else the version's default (it may not come in that finish) */
  const pickVersion = (printingId: string) => {
    const finish = printingId === entry.photo.printingId ? entry.photo.finish : null
    return change(() => api.updateScan(entry.photo.id, { printingId, finish, versionPicked: true }))
  }
  const remove = () => change(() => api.skipScan(entry.photo.id))
  return { busy, error, save, pickVersion, remove }
}

function cardOfScan({ photo }: ScanToAdd): ScanCard | null {
  return photo.printingId
    ? { id: photo.printingId, oracleId: null, name: photo.name ?? '', setCode: photo.setCode ?? '', setName: photo.setName ?? '',
        collectorNumber: photo.collectorNumber ?? '', imageNormal: photo.imageNormal, finishes: photo.finishes }
    : null
}
