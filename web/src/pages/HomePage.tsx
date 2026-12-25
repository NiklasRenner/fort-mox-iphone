import { useQuery } from '@tanstack/react-query'
import { useMemo } from 'react'
import { Link } from 'react-router'
import { api } from '../api/client'
import type { CollectionEntry } from '../api/types'
import CardTile from '../components/CardTile'
import { GearIcon } from '../components/icons'
import Legal from '../components/Legal'
import { ErrorBox, Loading } from '../components/Loading'
import Logo from '../components/Logo'
import PageArt from '../components/PageArt'
import PriceChart from '../components/PriceChart'
import Stat from '../components/Stat'
import { ButtonLink, Panel } from '../components/ui'
import { ownedSorters, type CardsSort } from '../lib/cardsView'
import { monthPct } from '../lib/collectionFilter'
import { date, money, moneyDelta, pct, pctChange, plural, trendClass } from '../lib/format'

/** Cards moving less than this (one copy's value) aren't news. */
const MOVER_MIN_CENTS = 100
const SHOWCASE = 6

/**
 * The collection at a glance: its value, what you paid, how it moved, and a few cards worth a look. Every number
 * and panel opens the Cards page sorted to match, where the full list lives.
 */
export default function HomePage() {
  return (
    <>
      <header className="home-bar">
        <span className="brand"><Logo /><span>Fort Mox</span></span>
        <Link to="/settings" className="icon-link" aria-label="Settings"><GearIcon /></Link>
      </header>
      <Collection />
      <Legal />
    </>
  )
}

function Collection() {
  const summary = useQuery({ queryKey: ['collection', 'summary'], queryFn: api.collectionSummary })
  const entries = useQuery({ queryKey: ['collection', 'entries'], queryFn: api.collection })
  const history = useQuery({ queryKey: ['collection', 'history'], queryFn: api.valueHistory })

  const picks = useMemo(() => {
    const all = entries.data ?? []
    const top = (sort: CardsSort, keep: (e: CollectionEntry) => boolean = () => true) =>
      all.filter(keep).sort(ownedSorters[sort]).slice(0, SHOWCASE)
    return {
      // bought, added by hand or scanned: whatever came in last
      recent: top('added'),
      moving: top('change', (e) => (e.unitValueCents ?? 0) >= MOVER_MIN_CENTS && (monthPct(e) ?? 0) > 0),
    }
  }, [entries.data])

  if (summary.isLoading || entries.isLoading) return <Loading what="Opening the fort" />
  if (summary.error) return <ErrorBox error={summary.error} />
  if (entries.error) return <ErrorBox error={entries.error} />

  const s = summary.data!
  if (s.cards === 0) {
    return (
      <div className="hero-empty">
        <h1>Your fort is empty</h1>
        <p>Scan your cards, import your Cardmarket orders, or open a Fort Mox file from a computer or another phone.</p>
        <div className="toolbar">
          <ButtonLink to="/scan" variant="primary">Scan cards</ButtonLink>
          <ButtonLink to="/settings/data">Import orders</ButtonLink>
          <ButtonLink to="/settings/backup">Open a file</ButtonLink>
        </div>
      </div>
    )
  }

  // Gain only over copies with a known purchase price, so opened or traded cards don't skew it
  const totalGain = s.pricedValueCents - s.paidCents
  const monthDelta = s.valueCents - s.valuePrevCents

  return (
    <div className="stack">
      <PageArt src={picks.recent[0]?.card.imageArtCrop} artist={picks.recent[0]?.card.artist} />
      {/* Home leads with the collection's value instead of a title. */}
      <header className="page-head value-head">
        <h1 className="sr-only">Home</h1>
        <div className="stat-label">Collection value</div>
        <div className="value-row">
          <span className="value-big">{money(s.valueCents)}</span>
          <span className="muted small">
            <Link to="/cards">{plural(s.cards, 'card')} · {plural(s.uniquePrintings, 'printing')}</Link> · prices of {date(s.priceDate)}
          </span>
        </div>
      </header>
      <section className="stats">
        {s.paidCents > 0 && (
          <>
            <Link className="stat-link" to="/cards?sort=value">
              <Stat label="Paid" value={money(s.paidCents)} />
            </Link>
            <Link className="stat-link" to="/cards?sort=gain">
              <Stat label="Gain since bought" value={moneyDelta(totalGain)} tone={trendClass(totalGain)}
                    sub={pct(pctChange(s.paidCents, s.pricedValueCents))} />
            </Link>
          </>
        )}
        {s.previousPriceDate && s.previousPriceDate !== s.priceDate && (
          <Link className="stat-link" to="/cards?sort=change">
            <Stat label={`Since ${date(s.previousPriceDate)}`} value={moneyDelta(monthDelta)} tone={trendClass(monthDelta)}
                  sub={pct(pctChange(s.valuePrevCents, s.valueCents))} />
          </Link>
        )}
      </section>

      {history.data && history.data.length > 1 && (
        <Panel title="Value over time">
          <PriceChart points={history.data.map((p) => ({ date: p.date, value: p.valueCents, estimated: p.estimated }))}
                      label="Value" height={220} />
        </Panel>
      )}

      {picks.recent.length > 0 && <Showcase title="Recently added" to="/cards?sort=added" entries={picks.recent} />}
      {picks.moving.length > 0 && <Showcase title="Rising this month" to="/cards?sort=change" entries={picks.moving} />}
    </div>
  )
}

function Showcase({ title, to, entries }: { title: string; to: string; entries: CollectionEntry[] }) {
  return (
    <Panel title={title} actions={<Link to={to} className="small">See all</Link>}>
      <div className="grid">
        {entries.map((e) => (
          <CardTile key={`${e.card.idProduct}-${e.foil}`} card={e.card} foil={e.foil} quantity={e.quantity} />
        ))}
      </div>
    </Panel>
  )
}
