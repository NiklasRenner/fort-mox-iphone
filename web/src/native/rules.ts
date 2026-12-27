/**
 * What native pages can ask. The app runs these rules itself, without a web page (App/Rules.swift): every function here
 * becomes a Swift function, and every type it mentions a Swift type (native/swift.ts). So only plain data goes in and
 * out, a number is a whole number unless it says Fraction, and an answer's type has a name.
 */
import type {
  CardTag, DeckBoard, DeckImportReport, DeckPrinting, LinkCandidate, MoversView, PricePoint, ScanDeckTarget, ScanFinish, ScanImportOutcome, ScanSession, SearchResult, Status,
} from '../api/types'
import type { GroupBy, SortBy } from '../lib/deck'
import { SEARCH_SYNTAX, type SyntaxRow } from '../lib/searchSyntax'
import * as cards from '../phone/catalog'
import type { Search } from '../phone/catalog'
import * as decks from '../phone/decks'
import type { DeckCardChange } from '../phone/decks'
import * as places from '../phone/places'
import type { CardToAdd, Changed, Place, PlaceKind } from '../phone/places'
import * as prices from '../phone/prices'
import type { MoversAsked } from '../phone/prices'
import * as scans from '../phone/scans'
import type { ScansInto } from '../phone/scans'
import { status } from '../phone/shell'
import * as pages from './pages'
import type { AddView, CardsAsked, CardSeen, CardsFound, CardView, DeckFinds, DeckPage, DeckTile, HomeView, PlaceView, Scanned, ScanPlan, Tile } from './pages'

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
  deckPage(id: number, by: GroupBy, sort: SortBy, q?: string): Promise<DeckPage>
  /** Cards to add to a deck, found as on the Cards page. */
  deckFinds(deck: number, asked: CardsAsked): Promise<DeckFinds>
  /** Every scanned card that isn't in the collection yet. */
  scanned(): Promise<Scanned>
  scanPlan(chosen: number[], repeatsToo: boolean, ownedToo: boolean): Promise<ScanPlan>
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
  linkCandidates(idProduct: number): Promise<LinkCandidate[]>
  /** Cards and prices must be matched again after this: Updates.start(.links). */
  pinLink(idProduct: number, scryfallId: string | null, note?: string): Promise<void>
  history(idProduct: number, days?: number): Promise<PricePoint[]>
  movers(asked: MoversAsked): Promise<MoversView>


  chooseCard(scan: number, printingId: string, finish: ScanFinish | null, versionPicked?: boolean): Promise<void>
  acceptScans(add: number[], skip: number[], deck?: ScanDeckTarget, remove?: number[], into?: ScansInto): Promise<ScanImportOutcome>
  scanSessions(): Promise<ScanSession[]>
  deleteScanSession(id: number | null): Promise<void>

  updateDeck(id: number, name: string, format: string, description: string | null): Promise<void>
  deleteDeck(id: number): Promise<void>
  importDeck(name: string, format: string | null, text: string): Promise<DeckImportReport>
  importIntoDeck(id: number, text: string, replace: boolean): Promise<DeckImportReport>
  exportDeck(id: number): Promise<string>
  changeDeckCard(deckId: number, cardId: number, to: DeckCardChange): Promise<void>
  deckPrintings(oracleId: string): Promise<DeckPrinting[]>
}

export const rules: Rules = {
  ...cards,
  ...decks,
  ...scans,
  ...places,
  ...pages,
  searchSyntax: () => Promise.resolve(SEARCH_SYNTAX),
  status,
  history: prices.history,
  movers: prices.movers,
  chooseCard: (id, printingId, finish, versionPicked) => scans.updateScan(id, { printingId, finish, versionPicked }),
  updateDeck: (id, name, format, description) => decks.updateDeck(id, { name, format, description }),
  importDeck: (name, format, text) => decks.importDeck({ name, format: format ?? undefined, text }),
}
