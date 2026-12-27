import type { LinkMethod } from '../api/types'

/**
 * How sure we are that a Cardmarket product shows the right Scryfall card, from most to least certain.
 * Core/catalog/sql/links.sql decides the method (and phone/catalog whether it is certain); this file only words it for people.
 */
export const linkMethodInfo: Record<LinkMethod, { label: string; badge: string | null; explain: string }> = {
  CARDMARKET_ID: {
    label: 'Exact', badge: null,
    explain: 'Scryfall names this Cardmarket listing.',
  },
  MANUAL: {
    label: 'Pinned by you', badge: null,
    explain: 'You picked this printing.',
  },
  SAME_NUMBER: {
    label: 'Same number', badge: null,
    explain: 'Same name and collector number.',
  },
  FREED_PRINTING: {
    label: 'Left-over printing', badge: null,
    explain: 'The only printing left over in the set.',
  },
  OTHER_LISTING: {
    label: 'Same printing', badge: null,
    explain: 'Cardmarket sells this printing more than once.',
  },
  SPECIAL_FOIL: {
    label: 'Special foil', badge: null,
    explain: 'A special foil that Cardmarket sells separately.',
  },
  WITHDRAWN: {
    label: 'Banned 2020', badge: 'Banned',
    explain: 'Banned by Wizards in 2020 for offensive content. Shown without its picture.',
  },
  SAME_SET: {
    label: 'Same set', badge: 'Variant',
    explain: 'The same card from the same set, maybe another version.',
  },
  TWIN_SET: {
    label: 'Other printing', badge: null,
    explain: 'The same card from an edition with the same list.',
  },
  NAME_ONLY: {
    label: 'Name only', badge: '≈ Art',
    explain: 'The same card, maybe from another set.',
  },
  NONE: {
    label: 'Not found', badge: 'No art',
    explain: 'No card with this name at Scryfall.',
  },
}

export const linkMethodOrder: LinkMethod[] = ['CARDMARKET_ID', 'MANUAL', 'SAME_NUMBER', 'FREED_PRINTING', 'OTHER_LISTING', 'SPECIAL_FOIL', 'TWIN_SET', 'WITHDRAWN', 'SAME_SET', 'NAME_ONLY', 'NONE']
