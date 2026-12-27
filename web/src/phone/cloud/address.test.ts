import { describe, expect, it } from 'vitest'
import { repository } from './address'

const first = (address: string) => { const { name, urls } = repository(address); return [name, urls[0]] }

describe('The address of a repository', () => {
  it('may be copied from the address bar, from "Clone", or typed', () => {
    for (const same of ['https://github.com/you/cards', 'https://github.com/you/cards.git', 'github.com/you/cards/', 'git@github.com:you/cards.git', 'https://www.GitHub.com/you/cards/settings/keys',
      ' ssh://git@github.com/you/cards.git ']) expect(first(same)).toEqual(['github.com/you/cards', 'git@github.com:you/cards.git'])
    expect(first('https://gitlab.com/group/sub/cards/-/settings/repository')).toEqual(['gitlab.com/group/sub/cards', 'git@gitlab.com:group/sub/cards.git'])
    expect(first('https://git.home.lan:3000/me/cards')).toEqual(['git.home.lan/me/cards', 'git@git.home.lan:me/cards.git'])
  })
  it('may be on any server', () => {
    expect(first('pi@raspberry:cards.git')).toEqual(['raspberry/cards', 'pi@raspberry:cards.git'])
    expect(first('pi@192.168.1.5:/srv/cards.git')).toEqual(['192.168.1.5/srv/cards', 'ssh://pi@192.168.1.5/srv/cards.git'])
    expect(first('ssh://me@nas.local:2222/volume1/cards')).toEqual(['nas.local:2222/volume1/cards', 'ssh://me@nas.local:2222/volume1/cards'])
    expect(repository('pi@raspberry:cards.git')).toMatchObject({ trusted: [], keyPage: null })
  })
  it('has a second way in where the site offers one', () => {
    expect(repository('github.com/you/cards').urls[1]).toBe('ssh://git@ssh.github.com:443/you/cards.git')
    expect(repository('gitlab.com/you/cards').urls[1]).toBe('ssh://git@altssh.gitlab.com:443/you/cards.git')
  })
  it('is refused when it is something else', () => {
    for (const no of ['', 'cards', 'you/cards', 'https://github.com', 'https://github.com/you', 'git@github.com:', 'https://github.com/you/ca rds', '/srv/cards.git', 'file:///srv/cards.git', '--upload-pack=x@y:z'])
      expect(() => repository(no), no).toThrow()
  })
})
