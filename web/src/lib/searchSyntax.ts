/** The search box's query language (src/phone/cardQuery.ts). Keep the two in step. */
export interface SyntaxRow { prefix: string; what: string; example: string }

export const SEARCH_SYNTAX: SyntaxRow[] = ([
  ['(none) or n:', 'Name contains', 'lightning bolt'],
  ['t:', 'Type line contains', 't:"legendary goblin"'],
  ['o:', 'Rules text contains (also oracle: or d:)', 'o:"draw a card"'],
  ['mv:', 'Mana value: exact, or a range with either end left out (also m: or cmc:)', 'mv:2-4'],
  ['c:', 'Colours include (c=: exactly, c<=: at most; c:c colourless, c:m multicoloured)', 'c:rg'],
  ['i:', 'Commander colour identity fits in these colours, colourless cards included (i= exactly, i>= at least)', 'i:wub otag:ramp'],
  ['s:', 'Set: a set code finds just that set, anything else the sets with a word in their name starting so', 's:kaladesh'],
  ['s=', 'Exactly the set with that name (or code)', 's=kaladesh'],
  ['r:', 'Rarity: c, u, r, m, s, b or the full word', 'r:mythic'],
  ['p:', 'Value in euro, as a range: p:-1 is up to 1 €, p:50- is 50 € and up', 'p:1-10'],
  ['y:', 'Release year, or a range of years', 'y:2010-2015'],
  ['is:owned', 'In your collection (Collected adds it for you); !is:owned for cards you lack', '!is:owned l:edh'],
  ['is:ownedcard', 'You own the card in some printing, maybe not this one; !is:ownedcard for cards you have in no printing', '!is:ownedcard f:edh'],
  ['own:', 'Copies of this listing you own (own:0 none)', 'own>=4'],
  ['deck:', 'In that deck (its name or id), commander and main board, each card shown in the deck\'s printing', 'deck:kefka !is:ownedcard'],
  ['otag:', 'What the card does, from Scryfall Tagger (tags below); also tag:', 'otag:removal c:b'],
  ['f:  l:  legal:', 'Legal in a format: standard, pioneer, modern, legacy, vintage, commander (edh), duel (Duel Commander, also dc), pauper', 'f:edh otag:ramp'],
  ['banned:  restricted:', 'Banned (or restricted) in a format; restricted:duel finds the banned commanders of Duel', 'banned:modern'],
  ['is:gamechanger', 'On the Commander Game Changers list (is:gc for short)', 'f:edh !is:gc'],
  ['!', 'Not: leave out matches of a term or a group', '!t:creature'],
  ['or  |', 'Either side matches', 't:goblin | t:elf'],
  ['and  &', 'Both match (same as side by side)', 'c:r & t:dragon'],
  ['( )', 'Group terms', 'c:r (t:goblin or t:dragon)'],
] as const).map(([prefix, what, example]) => ({ prefix, what, example }))
