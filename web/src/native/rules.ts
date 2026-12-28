/**
 * What native pages can ask. The app runs these rules itself, without a web page (App/Rules.swift): every function here
 * becomes a Swift function, and every type it mentions a Swift type (native/swift.ts). So only plain data goes in and
 * out, a number is a whole number unless it says Fraction, and an answer's type has a name.
 */
import type {
  CardTag, DeckBoard, DeckFormat, DeckImportReport, DeckPrinting, Finish, LinkCandidate, MoversView, PricePoint, SearchResult, Status,
} from '../api/types'
import type { GroupBy, SortBy } from '../lib/deck'
import { SEARCH_SYNTAX, type SyntaxRow } from '../lib/searchSyntax'
import * as catalog from '../phone/catalog'
import type { CardSet, Search } from '../phone/catalog'
import * as clouds from '../phone/cloud/cloud'
import type { CloudChoice, CloudStep, CloudView } from '../phone/cloud/cloud'
import * as decks from '../phone/decks'
import type { DeckCardChange } from '../phone/decks'
import * as places from '../phone/places'
import type { CardToAdd, Changed, Place, PlaceKind } from '../phone/places'
import * as prices from '../phone/prices'
import type { MoversAsked } from '../phone/prices'
import * as scans from '../phone/scans'
import type { ScanPlan, ScansAdded, ScansDeck, ScansHow, ScansInto } from '../phone/scans'
import { status } from '../phone/shell'
import { addView, type AddView } from './pages/add'
import { cardView, type CardView } from './pages/card'
import { cards, filterTags, setOf, type CardsAsked, type CardsFound, type TagGroup } from './pages/cards'
import { deckFinds, deckPage, deckTiles, type DeckFinds, type DeckPage, type DeckTile } from './pages/decks'
import { home, type HomeView } from './pages/home'
import { placeView, type PlaceView } from './pages/lists'
import { scanFinds, scanned, scanToCheck, sessionPage, type ScanFind, type Scanned, type ScanToCheck, type SessionPage } from './pages/scans'
import { tiles, type CardSeen, type Tile } from './pages/tiles'

/** The number of what was just made. */
export interface Made { id: number }

export interface Rules {
  status(): Promise<Status>

  home(): Promise<HomeView>
  cards(asked: CardsAsked): Promise<CardsFound>
  /** The cards of the same set, by number, the card itself among them. */
  setOf(idProduct: number): Promise<Tile[]>
  /** Cards you looked at, as they are now. */
  tiles(seen: CardSeen[]): Promise<Tile[]>
  cardView(idProduct: number): Promise<CardView>
  searchSyntax(): Promise<SyntaxRow[]>
  deckTiles(): Promise<DeckTile[]>
  /** `q`: shows only the cards that this search finds. */
  deckPage(id: number, by: GroupBy, sort: SortBy): Promise<DeckPage>
  /** Cards to add to a deck, found as on the Cards page. */
  deckFinds(deck: number, asked: CardsAsked): Promise<DeckFinds>
  /** The sessions with scanned cards that aren't in a collection yet, and the cards of the open one. */
  scanned(): Promise<Scanned>
  /** null when nothing waits in it any more. */
  sessionPage(id: number): Promise<SessionPage | null>
  /** What a scan could be. */
  scanToCheck(id: number): Promise<ScanToCheck>
  scanFinds(q: string): Promise<ScanFind[]>
  /** The top of the page of a collection or list; its cards come from `cards`. */
  placeView(kind: PlaceKind, id: number): Promise<PlaceView>
  addView(idProduct: number): Promise<AddView>

  /** Your collections, lists and decks. */
  places(): Promise<Place[]>
  makePlace(kind: PlaceKind, name: string): Promise<Made>
  renamePlace(kind: PlaceKind, id: number, name: string): Promise<void>
  coverPlace(kind: PlaceKind, id: number, idProduct: number): Promise<void>
  /** `cardsTo`: the collection that gets the cards of a collection. */
  deletePlace(kind: PlaceKind, id: number, cardsTo?: number): Promise<void>
  /** `got`: the rows of a list that these cards were on, which they leave. */
  addCards(kind: PlaceKind, id: number, cards: CardToAdd[], got?: number[]): Promise<Changed>
  /** `nos`: Tile.nos or CopyRow.nos. */
  moveCards(nos: number[], to: number): Promise<Changed>
  removeCards(kind: PlaceKind, nos: number[]): Promise<Changed>
  /** `nos`: DeckRow.id */
  moveInDeck(deck: number, nos: number[], board: DeckBoard): Promise<Changed>
  /** Takes a change back, by Changed.undo. */
  undo(change: string): Promise<void>

  search(asked: Search): Promise<SearchResult>
  cardTags(): Promise<CardTag[]>
  /** What the filters can choose from. */
  cardSets(): Promise<CardSet[]>
  filterTags(): Promise<TagGroup[]>
  linkCandidates(idProduct: number): Promise<LinkCandidate[]>
  /** Cards and prices must be matched again after this: Updates.start(.links). */
  pinLink(idProduct: number, scryfallId: string | null, note?: string): Promise<void>
  history(idProduct: number, days?: number): Promise<PricePoint[]>
  movers(asked: MoversAsked): Promise<MoversView>

  chooseCard(scan: number, printingId: string, finish: Finish | null): Promise<void>
  /** Off the list, without being added. */
  removeScans(ids: number[]): Promise<void>
  newScanSession(): Promise<void>
  openScanSession(id: number): Promise<void>
  renameScanSession(id: number, name: string): Promise<void>
  /** From this scan on. */
  splitScanSession(scan: number): Promise<Made>
  joinScanSessions(from: number, into: number): Promise<void>
  /** With every card that waits in it. */
  removeScanSession(id: number): Promise<void>
  scanPlan(chosen: number[], how: ScansHow): Promise<ScanPlan>
  acceptScans(chosen: number[], how: ScansHow, into: ScansInto, deck?: ScansDeck): Promise<ScansAdded>

  setDeckFormat(id: number, format: DeckFormat): Promise<void>
  importDeck(name: string, format: DeckFormat | null, text: string): Promise<DeckImportReport>
  importIntoDeck(id: number, text: string, replace: boolean): Promise<DeckImportReport>
  exportDeck(id: number): Promise<string>
  changeDeckCard(deckId: number, cardId: number, to: DeckCardChange): Promise<void>
  deckPrintings(oracleId: string): Promise<DeckPrinting[]>

  /** The cloud backup. Only App/Cloud.swift asks these: they wait for each other, and that only works within one engine. */
  cloud(): Promise<CloudView>
  /** What an address leads to, or null while it isn't one. */
  cloudAt(address: string): Promise<CloudView | null>
  /** `trusted`: the fingerprint you said yes to, after the step "trust". */
  cloudConnect(address: string, trusted?: string): Promise<CloudStep>
  cloudChoose(choice: CloudChoice): Promise<CloudStep>
  cloudSync(): Promise<CloudStep>
  /** Something changed since the last time. */
  cloudWaits(): Promise<boolean>
  cloudLeave(): Promise<void>
}

export const rules: Rules = {
  status,

  home, cards, setOf, tiles, cardView, deckTiles, deckPage, deckFinds, scanned, sessionPage, scanToCheck, scanFinds, placeView, addView,
  searchSyntax: () => Promise.resolve(SEARCH_SYNTAX),

  places: places.places,
  makePlace: places.makePlace,
  renamePlace: places.renamePlace,
  coverPlace: places.coverPlace,
  deletePlace: places.deletePlace,
  addCards: places.addCards,
  moveCards: places.moveCards,
  removeCards: places.removeCards,
  moveInDeck: places.moveInDeck,
  undo: places.undo,

  search: catalog.search,
  cardTags: catalog.cardTags,
  cardSets: catalog.cardSets,
  filterTags,
  linkCandidates: catalog.linkCandidates,
  pinLink: catalog.pinLink,
  history: prices.history,
  movers: prices.movers,

  chooseCard: scans.chooseCard,
  removeScans: scans.removeScans,
  newScanSession: scans.newScanSession,
  openScanSession: scans.openScanSession,
  renameScanSession: scans.renameScanSession,
  splitScanSession: scans.splitScanSession,
  joinScanSessions: scans.joinScanSessions,
  removeScanSession: scans.removeScanSession,
  scanPlan: scans.scanPlan,
  acceptScans: scans.acceptScans,

  setDeckFormat: decks.setDeckFormat,
  importDeck: (name, format, text) => decks.importDeck({ name, format: format ?? undefined, text }),
  importIntoDeck: decks.importIntoDeck,
  exportDeck: decks.exportDeck,
  changeDeckCard: decks.changeDeckCard,
  deckPrintings: decks.deckPrintings,

  cloud: clouds.cloud,
  cloudAt: clouds.cloudAt,
  cloudConnect: clouds.cloudConnect,
  cloudChoose: clouds.cloudChoose,
  cloudSync: clouds.cloudSync,
  cloudWaits: clouds.cloudWaits,
  cloudLeave: clouds.cloudLeave,
}
