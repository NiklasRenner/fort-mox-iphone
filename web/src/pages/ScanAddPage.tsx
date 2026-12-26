import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { useSearchParams } from 'react-router'
import { api } from '../api/client'
import type { ScanImportOutcome } from '../api/types'
import { ErrorBox, Loading } from '../components/Loading'
import PageArt from '../components/PageArt'
import DeckOptions from '../components/scan/DeckOptions'
import OwnedScans from '../components/scan/OwnedScans'
import { FinishRow, FixRow, RepeatRow, VersionRow } from '../components/scan/ScanRows'
import SessionPicker from '../components/scan/SessionPicker'
import { Button, ButtonLink, PageHeader, Panel } from '../components/ui'
import { plural } from '../lib/format'
import { SCAN_ART } from '../lib/pageArt'
import {
  decide, deckTarget, defaultChoice, defaultRepeatChoice, findRepeats, groupBySession, NO_DECK, pickSessions,
  repeatsToRemove, splitReady, type DeckChoice, type DuplicateChoice, type DuplicateGroup, type RepeatChoice,
  type RepeatGroup,
} from '../lib/scanImport'
import { useTask } from '../lib/useTask'
import { scrollTo } from '../lib/scroller'

/** The steps, in the order you'd naturally go: what to add, what's wrong, finishes, what you have, the deck. */
const STEPS = [
  ['scans', 'Sessions'], ['fix', 'Fix'], ['finish', 'Finishes'], ['owned', 'Already owned'], ['deck', 'Add'],
] as const
type Step = (typeof STEPS)[number][0]

/**
 * Scanned cards on their way into the collection, as a short flow: pick the sessions, fix what wasn't recognised, which
 * version it is and what was read twice, check finishes, decide about cards you already have, optionally save them as a
 * deck, then add. A step with nothing to decide is left out. Card and finish fixes are saved right away; the rest is
 * decided at the final Add.
 */
export default function ScanAddPage() {
  const q = useQuery({ queryKey: ['scans-to-add'], queryFn: api.scansToAdd })
  const sessionsQ = useQuery({ queryKey: ['scan-sessions'], queryFn: api.scanSessions })
  const [params, setParams] = useSearchParams()
  const qc = useQueryClient()
  /** where you are; the outcome once the cards are added */
  const [at, setAt] = useState<Step | ScanImportOutcome | null>(null)
  const [deck, setDeck] = useState<DeckChoice>(NO_DECK)
  const [repeatChoices, setRepeatChoices] = useState<Record<string, RepeatChoice>>({})
  const [ownedChoices, setOwnedChoices] = useState<Record<string, DuplicateChoice>>({})
  const { busy, error, run, clearError } = useTask()
  const forgetChoices = () => {
    setDeck(NO_DECK)
    setRepeatChoices({})
    setOwnedChoices({})
  }
  const refresh = () => {
    void qc.invalidateQueries({ queryKey: ['scan-sessions'] })
    return qc.invalidateQueries({ queryKey: ['scans-to-add'] })
  }

  if (q.isPending || sessionsQ.isPending) return <Loading />
  if (q.error ?? sessionsQ.error) return <ErrorBox error={q.error ?? sessionsQ.error} />
  if (at !== null && typeof at === 'object') return <Added result={at} more={q.data.length} onNext={() => setAt(null)} />
  if (q.data.length === 0) {
    return (
      <div className="stack">
        <PageArt {...SCAN_ART} />
        <PageHeader title="Add to collection" back={{ to: '/scan', label: 'Scan' }} />
        <p className="empty">No scanned cards are waiting.</p>
      </div>
    )
  }
  const groups = groupBySession(q.data, sessionsQ.data!)
  const selected = pickSessions(groups, params.get('sessions'))
  const list = groups.filter((g) => selected.includes(g.key)).flatMap((g) => g.entries)
  const single = selected.length === 1 ? groups.find((g) => g.key === selected[0])?.session : undefined
  const choose = (keys: string[]) => {
    setParams(keys.length ? { sessions: keys.join(',') } : {}, { replace: true })
    forgetChoices()
  }

  const unrecognised = list.filter((e) => e.problem)
  const unclear = list.filter((e) => !e.problem && e.versions.length > 1)
  const repeats = findRepeats(list)
  const repeatChoice = (g: RepeatGroup) => repeatChoices[g.key] ?? defaultRepeatChoice(g)
  const removed = repeatsToRemove(repeats, repeatChoice)
  const active = list.filter((e) => !removed.includes(e.photo.id))
  const { fresh, duplicates } = splitReady(active)
  const ownedChoice = (g: DuplicateGroup) => ownedChoices[g.key] ?? defaultChoice(g)
  const plan = decide(fresh, duplicates, ownedChoice)
  const cards = active.filter((e) => !e.problem)
  const stillUnclear = active.filter((e) => unclear.includes(e)).length
  const stillBroken = active.filter((e) => e.problem).length

  const counts: Record<Step, number> = {
    scans: groups.length > 1 ? list.length : 0,
    fix: unrecognised.length + unclear.length + repeats.length,
    finish: 0,
    owned: duplicates.length,
    deck: 0,
  }
  const useful = (s: Step) => s === 'deck' || (s === 'finish' ? cards.length > 0 : counts[s] > 0)
  const step = at ?? STEPS.find(([s]) => useful(s))![0]
  // the step you're on stays, also when you've just dealt with the last thing in it
  const steps = STEPS.filter(([s]) => s === step || useful(s))
  const index = steps.findIndex(([s]) => s === step)
  const next = steps[index + 1]
  const prev = steps[index - 1]
  const go = (s: Step) => { setAt(s); clearError(); scrollTo(0) }

  const add = () => run(async () => {
    const r = await api.acceptScans(plan.add, plan.skip, deckTarget(deck), removed)
    setAt(r)
    forgetChoices()
    if (r.deckId != null) void qc.invalidateQueries({ queryKey: ['decks'] })
    void qc.invalidateQueries({ queryKey: ['collection'] })
    void qc.invalidateQueries({ queryKey: ['card'] })
    await refresh()
    scrollTo(0)
  })

  return (
    <div className="stack">
      <PageArt {...SCAN_ART} />
      <PageHeader title="Add to collection" back={{ to: '/scan', label: 'Scan' }} />
      <ol className="flow-steps" aria-label="Steps">
        {steps.map(([s, label], i) => (
          <li key={s}>
            <button type="button" className={`${s === step ? 'on' : ''} ${i < index ? 'done' : ''}`}
                    aria-current={s === step ? 'step' : undefined} onClick={() => go(s)}>
              <span className="step-n">{i + 1}</span>
              <span className="step-label">{label}</span>
              {counts[s] > 0 && <span className="step-count">{counts[s]}</span>}
            </button>
          </li>
        ))}
      </ol>

      {step === 'scans' && (
        <SessionPicker groups={groups} selected={selected} onChange={choose} />
      )}

      {step === 'fix' && (
        <>
          {counts.fix === 0 && <p className="empty">All fixed.</p>}
          {unrecognised.length > 0 && (
            <Panel title="Which card?" count={unrecognised.length} tone="attention">
              <ul className="live-list">
                {unrecognised.map((e) => <FixRow key={e.photo.id} entry={e} onChanged={refresh} />)}
              </ul>
            </Panel>
          )}
          {unclear.length > 0 && (
            <Panel title="Which version?" count={unclear.length} tone="attention">
              <p className="small muted">Compare the set code and number at the bottom left, and the stamp in the lower right of the art.</p>
              <ul className="live-list">
                {unclear.map((e) => <VersionRow key={e.photo.id} entry={e} onChanged={refresh} />)}
              </ul>
            </Panel>
          )}
          {repeats.length > 0 && (
            <Panel title="Scanned twice?" count={repeats.length} tone="attention">
              <ul className="live-list">
                {repeats.map((g) => (
                  <RepeatRow key={g.key} group={g} value={repeatChoice(g)}
                             onChange={(v) => setRepeatChoices((c) => ({ ...c, [g.key]: v }))} />
                ))}
              </ul>
            </Panel>
          )}
        </>
      )}

      {step === 'finish' && (
        <Panel title="Finishes" count={cards.length}>
          <ul className="live-list">
            {cards.map((e) => <FinishRow key={e.photo.id} entry={e} onChanged={refresh} />)}
          </ul>
        </Panel>
      )}

      {step === 'owned' && (
        <OwnedScans groups={duplicates} choice={ownedChoice}
                    onChange={(key, v) => setOwnedChoices((c) => ({ ...c, [key]: v }))}
                    onAll={(f) => setOwnedChoices(Object.fromEntries(duplicates.map((g) => [g.key, f(g)])))} />
      )}

      {step === 'deck' && (
        <Panel tone="attention">
          <DeckOptions value={deck} onChange={setDeck} cards={cards} defaultName={single?.name} />
          <div className="scan-summary">
            <p className="small">
              {plural(plan.add.length, 'card')} into your collection
              {plan.skip.length > 0 && <>, {plan.skip.length} skipped as already owned</>}
              {removed.length > 0 && <>, {plural(removed.length, 'repeat')} removed</>}
              {stillUnclear > 0 && <>; {stillUnclear} as the suggested version</>}
              {stillBroken > 0 && <>; {stillBroken} not recognised, left for later</>}.
            </p>
            {error && <p className="down small">{error}</p>}
            <Button variant="primary" size="lg"
                    disabled={busy || plan.add.length + plan.skip.length + removed.length === 0
                      || (deck.on && deck.mode === 'existing' && deck.deckId == null)}
                    onClick={() => void add()}>
              {busy ? 'Adding…' : `Add ${plural(plan.add.length, 'card')}${deck.on ? ' and save the deck' : ''}`}
            </Button>
          </div>
        </Panel>
      )}

      <div className="step-nav">
        {prev ? <Button variant="ghost" onClick={() => go(prev[0])}>← {prev[1]}</Button> : <span />}
        {next && <Button variant="primary" disabled={list.length === 0} onClick={() => go(next[0])}>Next: {next[1]}</Button>}
      </div>
    </div>
  )
}

function Added({ result: r, more, onNext }: { result: ScanImportOutcome; more: number; onNext: () => void }) {
  return (
    <div className="stack">
      <PageArt {...SCAN_ART} />
      <PageHeader title="Added" back={{ to: '/scan', label: 'Scan' }} />
      <Panel tone="box">
        <p role="status">
          {plural(r.added, 'card')} added to your collection
          {r.skipped > 0 && <>, {r.skipped} skipped</>}
          {r.deckId !== null && <>, {r.deckCards} in the deck</>}.
          {r.notAdded.length > 0 && <> {r.notAdded.length} couldn't be added.</>}
        </p>
        <div className="toolbar">
          {r.deckId !== null && <ButtonLink to={`/decks/${r.deckId}`} variant="primary">Open the deck</ButtonLink>}
          <ButtonLink to="/cards?sort=added">See your cards</ButtonLink>
          {more > 0 && <Button onClick={onNext}>Add the other {plural(more, 'card')}</Button>}
        </div>
      </Panel>
    </div>
  )
}
