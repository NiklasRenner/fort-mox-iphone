import { useQuery } from '@tanstack/react-query'
import { api } from '../api/client'
import { SEARCH_SYNTAX } from '../lib/searchSyntax'

/** A short reference; clicking an example searches for it. */
export default function SearchSyntax({ onPick }: { onPick: (q: string) => void }) {
  const tags = useQuery({ queryKey: ['card-tags'], queryFn: api.cardTags, staleTime: 3_600_000 })
  const known = (tags.data ?? []).filter((t) => t.cards > 0)
  return (
    <section className="panel syntax" aria-label="Search syntax">
      <p className="muted small">
        Terms side by side must all match, e.g. <code>t:creature c:g mv&lt;=3 o:trample</code>. Use quotes for phrases. mv:, p:, y: and own: also take &lt; &lt;= &gt; &gt;= = !=, e.g. <code>mv&lt;=2</code>.
      </p>
      <table>
        <tbody>
          {SEARCH_SYNTAX.map(({ prefix, what, example }) => (
            <tr key={prefix}>
              <td><code>{prefix}</code></td>
              <td>{what}</td>
              <td><button type="button" className="pick" onClick={() => onPick(example)}>{example}</button></td>
            </tr>
          ))}
        </tbody>
      </table>
      <p className="muted small">
        otag: labels{known.length === 0 && ' (downloaded from Scryfall in the background; none yet)'}:{' '}
        {known.map((t, i) => (
          <span key={t.name}>
            {i > 0 && ' · '}
            <button type="button" className="pick" title={`${t.cards.toLocaleString('da-DK')} cards`} onClick={() => onPick(`otag:${t.name}`)}>{t.name}</button>
          </span>
        ))}
      </p>
    </section>
  )
}
