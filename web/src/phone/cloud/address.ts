/** Where the repository of a cloud backup is. Any server that speaks git over SSH will do; of a few we know more. No database here. */
import { Refused } from '../db'

export interface Repository {
  /** "github.com/you/cards" */
  name: string
  /** To try in this order. */
  urls: string[]
  /** Fingerprints of the server's keys, where its owner publishes them; of another server you are asked once. */
  trusted: string[]
  /** Where you give the server this phone's key. */
  keyPage: string | null
}

/** Published by each: docs.github.com "GitHub's SSH key fingerprints", docs.gitlab.com "GitLab.com settings", docs.codeberg.org "SSH fingerprints" (Dec 2026). */
const KNOWN: Record<string, { trusted: string[]; keyPage: string; alternative?: string }> = {
  'github.com': {
    trusted: ['SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU', 'SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM', 'SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s'],
    keyPage: '/settings/keys/new',
    // for networks that only let web pages through
    alternative: 'ssh.github.com:443',
  },
  'gitlab.com': {
    trusted: ['SHA256:eUXGGm1YGsMAS7vkcx6JOJdOGHPem5gQp4taiCfCLB8', 'SHA256:HbW3g8zUjNSksFbqTiUWPWg2Bq1x8xdGUrliXFzSnUw'],
    keyPage: '/-/settings/repository',
    alternative: 'altssh.gitlab.com:443',
  },
  'codeberg.org': {
    trusted: ['SHA256:mIlxA9k46MmM6qdJOdMnAQpzGxF4WIVVL+fj+wZbw0g', 'SHA256:T9FYDEHELhVkulEKKwge5aVhVTbqCW0MIRwAfpARs/E', 'SHA256:6QQmYi4ppFS4/+zSZ5S4IU+4sa6rwvQ4PbhCtPEBekQ'],
    keyPage: '/settings/keys',
  },
}

const HOST = '[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?', USER = '[\\w.-]+'

/** Reads what a site shows in its address bar or under "Clone", and what you would give to git yourself. */
export function repository(typed: string): Repository {
  const text = typed.trim()
  const web = new RegExp(`^(?:https?://(?:[^/@]+@)?)?(${HOST}\\.[a-z0-9-]+)(?::\\d+)?/(.+)$`, 'i').exec(text)
  const ssh = new RegExp(`^ssh://(?:(${USER})@)?(${HOST})(?::(\\d+))?/(.+)$`, 'i').exec(text)
  const short = new RegExp(`^(${USER})@(${HOST}):(?!/*$)(.+)$`, 'i').exec(text)
  const found = ssh ? { user: ssh[1] ?? 'git', host: ssh[2], port: ssh[3], path: `/${ssh[4]}` }
    : short ? { user: short[1], host: short[2], port: undefined, path: short[3] }
    : web ? { user: 'git', host: web[1], port: undefined, path: web[2] } : undefined
  if (!found || /[\s?#\\]/.test(found.path)) throw new Refused("That isn't the address of a repository. It looks like https://github.com/you/cards")
  const host = found.host.toLowerCase().replace(/^www\./, ''), known = KNOWN[host]
  let path = found.path.replace(/\/+$/, '')
  // a page inside the repository will do too
  if (web && !ssh && !short) path = host === 'gitlab.com' ? path.replace(/\/-\/.*$/, '') : known ? path.split('/').slice(0, 2).join('/') : path
  const plain = path.replace(/^\/+/, '').replace(/\.git$/, '')
  if (known && !/^[^/]+(\/[^/]+)+$/.test(plain)) throw new Refused(`Add the name of the repository, like ${host}/you/cards`)
  if (known || web) path = `${plain}.git`
  const port = found.port && found.port !== '22' ? `:${found.port}` : ''
  return {
    name: `${host}${port}/${plain}`,
    // "user@host:path" starts in the user's own folder there, ssh:// at the top
    urls: [found.port || path.startsWith('/') ? `ssh://${found.user}@${host}${port}/${path.replace(/^\/+/, '')}` : `${found.user}@${host}:${path}`,
      ...(known?.alternative && !port ? [`ssh://${found.user}@${known.alternative}/${path}`] : [])],
    trusted: known?.trusted ?? [],
    keyPage: known ? `https://${host}/${plain}${known.keyPage}` : null,
  }
}
