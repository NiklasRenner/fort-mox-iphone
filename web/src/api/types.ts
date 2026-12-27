// What the pages get to work with. Money is always euro cents (integers).

/** A number that needn't be whole; every plain `number` here is (native pages rely on that, see src/native/rules.ts). */
export type Fraction = number

/** How a card is finished; see lib/finish. */
export type Finish = 'nonfoil' | 'foil' | 'etched'
/** On a list any may do. */
export type AnyFinish = 'any' | 'nonfoil' | 'foil' | 'etched'

export interface CardSummary {
  idProduct: number
  name: string
  setName: string | null
  setCode: string | null
  collectorNumber: string | null
  rarity: string | null
  releasedAt: string | null
  oracleId: string | null
  /** EXACT: Scryfall knows this Cardmarket product. NAME: matched by name, art may be another printing. */
  matchType: 'EXACT' | 'NAME' | 'NONE'
  imageNormal: string | null
  imageArtCrop: string | null
  trend: number | null
  trendFoil: number | null
  low: number | null
  lowFoil: number | null
  avg7: number | null
  avg7Foil: number | null
  /** About a month before the latest price guide. */
  trendPrev: number | null
  trendFoilPrev: number | null
  /** What a copy is worth: the higher of trend and low (trend lags spikes; low alone includes bad and foreign
   *  copies). Null when there is no trend. *Prev is about a month earlier. */
  value: number | null
  valueFoil: number | null
  valuePrev: number | null
  valueFoilPrev: number | null
  /** How the Cardmarket product was tied to a Scryfall printing (see Core/catalog/sql/links.sql). */
  linkMethod: LinkMethod
  /** We know which card this is (LinkMethod.certain); otherwise the art may be another version. */
  linkCertain: boolean
  /** Plain-language reason for the link, e.g. which anchor set and collector number were used. */
  linkNote: string | null
  /** The Scryfall printing this listing is; null when it only borrows the art of one. */
  printingId: string | null
  /** What this listing sells when Cardmarket split its printing by finish: nonfoil, foil, etched or a special foil
   *  by Scryfall's name (surgefoil, silverfoil, ...); null = every finish. */
  finish: string | null
  /** Scryfall's name for this listing's special foil, when we know its foil is one (see lib/listings.ts). */
  foilTreatment: string | null
  /** Back face of a double-faced card, else null. */
  imageBack: string | null
  /** Who drew the art shown. */
  artist: string | null
}

export type LinkMethod = 'CARDMARKET_ID' | 'MANUAL' | 'SAME_NUMBER' | 'FREED_PRINTING' | 'OTHER_LISTING' | 'SPECIAL_FOIL' | 'WITHDRAWN' | 'SAME_SET' | 'TWIN_SET' | 'NAME_ONLY' | 'NONE'

export interface LinkCandidate {
  id: string
  name: string
  setName: string
  setCode: string
  collectorNumber: string
  releasedAt: string | null
  imageNormal: string | null
  promo: boolean
  borderColor: string | null
  cardmarketId: number | null
}

export interface MethodCount { method: LinkMethod; certain: boolean; products: number; owned: number }

export interface CardExpansion {
  idExpansion: number
  name: string | null
  anchorSetCode: string | null
  anchorSetName: string | null
  /** LINKED: Scryfall gives Cardmarket ids for this set. SAME_CARDS: a reprint with the same card list (e.g. foreign white-bordered). */
  anchorMethod: 'LINKED' | 'SAME_CARDS' | null
  coverage: Fraction | null
  products: number
  exact: number
  manual: number
  sameNumber: number
  sameSet: number
  twinSet: number
  nameOnly: number
  none: number
  owned: number
  ownedUncertain: number
}

export interface CardDataOverview { methods: MethodCount[]; expansions: CardExpansion[] }

export interface CardDetails {
  manaCost?: string
  typeLine?: string
  /** Power/toughness, loyalty or defense, per face like typeLine (" // 9/7" when only the back has one). */
  stats?: string
  oracleText?: string
  flavorText?: string
  /** the other name a crossover printing carries (Secret Lair Marvel etc.), e.g. "Earth's Mightiest Emblem" */
  flavorName?: string
  artist?: string
  imageLarge?: string
  imageBack?: string
  /** A single-faced card's printed back (the Magic back, or e.g. Collector's Edition's own). */
  cardBack?: string
  finishes?: string
  frameEffects?: string
  promo?: number
  fullArt?: number
  scryfallUri?: string
  cardmarketUri?: string
  /** Scryfall's legalities for the formats search knows, as JSON: {"modern":"banned","commander":"legal",...} */
  legalities?: string
  /** 1 when the card is on Commander's game changer list */
  gameChanger?: number
}

export interface OrderLine {
  id: number
  orderId: string
  lineNo: number
  idProduct: number
  quantity: number
  name: string
  expansion: string | null
  collectorNumber: string | null
  rarity: string | null
  condition: string | null
  language: string | null
  foil: boolean
  unitPriceCents: number
  kind: 'SINGLE' | 'OTHER'
  collectionStatus: string | null
  purchasedAt: string
  /** Set when the whole order was refunded or never arrived. */
  orderStatus: OrderStatus | null
  /** Copies from this line in your collection (not counted as owned while the order is marked). */
  inCollection: number
}

export type OrderStatus = 'REFUNDED' | 'NOT_RECEIVED'

export interface OrderDetail {
  order: OrderSummary
  lines: OrderLine[]
}

export interface CollectionItem {
  id: number
  idProduct: number
  quantity: number
  foil: boolean
  condition: string
  language: string | null
  unitPriceCents: number | null
  acquiredOn: string
  sourceOrderLine: number | null
  note: string | null
  addedAt: string
  /** The collection it is in, and the number of each copy. */
  collectionId: number
  nos: number[]
}

export interface CardDetail {
  card: CardSummary
  details: CardDetails
  /** Every Cardmarket listing of this card's printing, itself included (usually just one). */
  listings: CardSummary[]
  printings: CardSummary[]
  purchases: OrderLine[]
  owned: CollectionItem[]
  /** What the card does (removal, ramp ...), from Scryfall Tagger; search with f:<tag>. */
  tags: string[]
  /** Copies you own of each printing of this card, keyed by Scryfall printing id (or "product:<id>" for a listing
   *  that only borrows its art); see printingKey in lib/listings. */
  ownedPrintings: Record<string, number>
}

/** One f: label and how many cards have it. */
export interface CardTag {
  name: string
  cards: number
}

export interface PricePoint {
  date: string
  estimated: boolean
  low: number | null
  trend: number | null
  avg: number | null
  avg1: number | null
  avg7: number | null
  avg30: number | null
  lowFoil: number | null
  trendFoil: number | null
  avgFoil: number | null
  avg1Foil: number | null
  avg7Foil: number | null
  avg30Foil: number | null
}

export interface CollectionEntry {
  card: CardSummary
  foil: boolean
  quantity: number
  unitValueCents: number | null
  valueCents: number | null
  paidCents: number
  pricedQuantity: number
  unitValuePrevCents: number | null
  itemIds: number[]
  copies: CollectionCopy[]
}

/** One collection item behind a row. acquiredOn is yyyy-MM-dd (the order date for cards from orders). */
export interface CollectionCopy {
  id: number
  quantity: number
  unitPriceCents: number | null
  acquiredOn: string
  /** when it went into the collection (ISO instant) */
  addedAt: string
  /** the number of each copy */
  nos: number[]
}

export interface CollectionSummary {
  cards: number
  uniquePrintings: number
  valueCents: number
  /** Paid for the copies with a known purchase price (and a value today). */
  paidCents: number
  /** Today's value of those same copies: gain = pricedValueCents - paidCents. */
  pricedValueCents: number
  /** Value of every copy on previousPriceDate, about a month back. */
  valuePrevCents: number
  priceDate: string
  previousPriceDate: string
}

export interface ValuePoint {
  date: string
  valueCents: number
  estimated: boolean
}

/** What came of one order file. fileId: null when it held nothing new. */
export interface Imported {
  fileId: number | null
  added: number
  duplicates: number
  message: string
}

export interface PendingLine {
  id: number
  idProduct: number
  name: string
  expansion: string | null
  quantity: number
  foil: boolean
  unitPriceCents: number
  purchasedAt: string
}

export interface PendingView {
  lines: number
  cards: number
  preview: PendingLine[]
}

export interface SourceFile {
  id: number
  fileName: string
  kind: string
  sizeBytes: number
  importedAt: string
  summary: string | null
}

export interface Status {
  products: number
  scryfallCards: number
  orders: number
  orderLines: number
  collectionCards: number
  prices: { snapshots: number; first: string | null; last: string | null }
  /** when Scryfall made the card and tag files that were read last */
  cardsMade: string | null
  tagsMade: string | null
}

/** Getting new cards and prices. step: what it is doing now, null when nothing; part: how far a download is, 0 to 1. */
export type UpdateState =
  /** `part` of 1, when it is known how long the step takes */
  | { step: string; part: Fraction | null }
  /** `done`: what came of reading your own price guides */
  | { step: null; error: string | null; done?: string | null }

export interface Mover {
  card: CardSummary
  foil: boolean
  fromCents: number
  toCents: number
  changePct: Fraction
}

/** Period of a printing's set release; MODERN = 8th Edition (28 Jul 2003) onward. */
export type Era = 'ALL' | 'MODERN' | 'PRE_MODERN'

export interface MoversView {
  from: string
  to: string
  risers: Mover[]
  fallers: Mover[]
}

export interface OrderSummary {
  orderId: string
  purchasedAt: string
  articleCount: number
  merchandiseCents: number
  shippingCents: number
  feeCents: number
  totalCents: number
  sourceFile: string
  status: OrderStatus | null
  statusNote: string | null
  statusAt: string | null
  /** Collection cards that came from this order. */
  collectionCards: number
}

export type SearchSort = 'NAME' | 'PRICE_DESC' | 'PRICE_ASC' | 'NEWEST' | 'SET'

/** One page, and how many rows the search finds in all */
export interface SearchResult {
  cards: CardSummary[]
  count: number
}

/** A copy of your data in a file. */
export interface Backup {
  /** null: you closed the window without choosing one */
  copies: number | null
}

// ----- scanned cards -----

export interface ScanPhoto {
  id: number
  /** the photo's name; see api.scanImageUrl */
  uuid: string
  takenAt: string
  printingId: string | null
  finish: Finish | null
  /** from the printing, null when the card isn't known */
  name: string | null
  setCode: string | null
  setName: string | null
  collectorNumber: string | null
  imageNormal: string | null
  /** the finishes the printing comes in, e.g. "nonfoil,foil" (Scryfall) */
  finishes: string | null
  sessionId: number | null
}

/** A Scryfall printing. finishes: Scryfall's list, e.g. "nonfoil,foil". */
export interface ScanCard {
  id: string
  oracleId: string | null
  name: string
  setCode: string
  setName: string
  collectorNumber: string
  imageNormal: string | null
  finishes: string | null
}

/** One sitting at the live scanner, e.g. one deck. endedAt null: the open one, new scans join it. */
export interface ScanSession {
  id: number
  name: string
  startedAt: string
  endedAt: string | null
  /** cards to add */
  waiting: number
  /** photos the scanner is still working on */
  reading: number
}

/** A scanned card waiting to be added to the collection (Scan > Add scanned cards). */
export interface ScanToAdd {
  photo: ScanPhoto
  /** the finish it will be added in: the one picked, else normal (or the printing's only finish) */
  finish: Finish | null
  /** the Cardmarket listing it would be added as; null when it can't be added yet */
  idProduct: number | null
  foil: boolean
  /** copies of this printing in this finish already in the collection */
  owned: number
  /** why it can't be added yet, or null */
  problem: string | null
  /** could lead a Commander deck: offered first when picking the commander */
  canBeCommander: boolean
  /** a basic land or the like: copies scanned one after the other are expected, not a repeat */
  anyNumber: boolean
  /** the printings it could be when the scanner couldn't tell, the suggested one first; else empty */
  versions: ScanCard[]
}

export interface ScanImportOutcome {
  added: number
  skipped: number
  /** scans that couldn't be added (no card, no finish, not sold on Cardmarket) */
  notAdded: number[]
  /** the deck the scans also went into, when asked */
  deckId: number | null
  deckCards: number
}

/** Also register the scans as a deck: an existing one (deckId) or a new one (newName). */
export interface ScanDeckTarget {
  deckId?: number
  newName?: string
  format?: string
  /** scans that go on the commander board */
  commanders?: number[]
}

// ----- decks -----

export type DeckBoard = 'commander' | 'main' | 'maybe'
/** The formats a deck can have, by Scryfall's names, in the order you choose from. */
export type DeckFormat = 'commander' | 'duel' | 'modern' | 'pioneer' | 'standard' | 'legacy' | 'vintage' | 'pauper'

export interface Deck {
  id: number
  name: string
  /** A DeckFormat, or one that only a newer version of the app knows. */
  format: string
  description: string | null
  createdAt: string
  updatedAt: string
}

export interface DeckCard {
  id: number
  board: DeckBoard
  quantity: number
  finish: Finish
  scryfallId: string
  oracleId: string | null
  name: string
  setCode: string | null
  setName: string | null
  collectorNumber: string | null
  manaCost: string | null
  typeLine: string | null
  cmc: Fraction | null
  /** WUBRG letters */
  colorIdentity: string | null
  finishes: Finish[]
  imageNormal: string | null
  imageArtCrop: string | null
  imageBack: string | null
  artist: string | null
  gameChanger: boolean
  canBeCommander: boolean
  /** the Cardmarket listing that prices it (card page link); null when Cardmarket doesn't sell this printing */
  idProduct: number | null
  unitValueCents: number | null
  /** copies in your collection, any printing */
  owned: number
  /** copies of this very printing */
  ownedPrinting: number
  /** false: not legal in the deck's format; null: unknown */
  legal: boolean | null
  /** it is this deck's commander, and the format allows it only in the deck (Duel Commander) */
  bannedAsCommander: boolean
  outsideIdentity: boolean
  tooMany: boolean
}

export interface DeckSummary {
  /** commander + main deck */
  cards: number
  maybe: number
  valueCents: number
  ownedCards: number
  missingValueCents: number
  colorIdentity: string | null
  gameChangers: number
  /** the first commander's art (Scryfall art crop) */
  commanderArt: string | null
  /** Who drew it. */
  commanderArtist: string | null
  commanders: string[]
}

export interface DeckView {
  deck: Deck
  summary: DeckSummary
  cards: DeckCard[]
}

export interface DeckLineProblem {
  lineNo: number
  raw: string
  message: string
}

export interface DeckImportReport {
  deckId: number
  cards: number
  problems: DeckLineProblem[]
  notes: DeckLineProblem[]
}

/** A Scryfall printing, for "change printing" */
export interface DeckPrinting {
  id: string
  oracleId: string
  name: string
  setCode: string
  setName: string
  collectorNumber: string
  releasedAt: string | null
  finishes: string | null
  imageNormal: string | null
}

/** The Cards page's Owned view: owned listings matching the query, and those in the printing a deck: term names. */
export interface OwnedMatches {
  ids: number[]
  preferred: number[]
}
