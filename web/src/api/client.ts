/** Everything the pages can ask for, through react-query. The answers come from the phone itself (src/phone). */
import * as cards from '../phone/catalog'
import * as collection from '../phone/collection'
import * as decks from '../phone/decks'
import * as orders from '../phone/orders'
import * as prices from '../phone/prices'
import * as scans from '../phone/scans'
import { status, theShell } from '../phone/shell'
import type { ScanPhoto } from './types'

export const api = {
  status,
  updateState: () => theShell().updateState(),
  update: (what: 'needed' | 'everything') => theShell().update(what),

  search: cards.search,
  ownedMatches: cards.ownedMatches,
  card: cards.card,
  cardTags: cards.cardTags,
  cardData: cards.cardData,
  cardDataProducts: cards.cardDataProducts,
  linkCandidates: cards.linkCandidates,
  pinLink: (id: number, scryfallId: string | null, note?: string) => cards.pinLink(id, scryfallId, note).then(() => theShell().update('links')),
  history: prices.history,
  movers: prices.movers,

  collection: collection.entries,
  collectionSummary: collection.summary,
  valueHistory: collection.valueHistory,
  pending: collection.pending,
  acceptPending: collection.acceptPending,
  declinePending: collection.declinePending,
  addItem: collection.addItem,
  updateItem: collection.updateItem,
  deleteItem: collection.deleteItem,

  orders: orders.orders,
  order: orders.order,
  setOrderStatus: orders.setOrderStatus,
  files: orders.files,
  importOrders: orders.importOrders,

  saveBackup: () => theShell().saveBackup(),
  openBackup: () => theShell().openBackup(),
  restoreBackup: () => theShell().restoreBackup(),

  /** Opens the camera; done when it closes. */
  scan: () => theShell().scan(),
  scansToAdd: scans.scansToAdd,
  updateScan: scans.updateScan,
  skipScan: scans.skipScan,
  acceptScans: scans.acceptScans,
  scanSessions: scans.scanSessions,
  currentScanSession: scans.currentScanSession,
  startScanSession: scans.startScanSession,
  endScanSession: scans.endScanSession,
  deleteScanSession: scans.deleteScanSession,
  copy: (text: string) => theShell().copy(text),
  scanImageUrl: (p: Pick<ScanPhoto, 'uuid'>) => `/scans/${p.uuid}.jpg`,

  decks: decks.decks,
  deck: decks.deck,
  createDeck: decks.createDeck,
  updateDeck: decks.updateDeck,
  deleteDeck: decks.deleteDeck,
  importDeck: decks.importDeck,
  importIntoDeck: decks.importIntoDeck,
  exportDeck: decks.exportDeck,
  addDeckCard: decks.addDeckCard,
  changeDeckCard: decks.changeDeckCard,
  deckPrintings: decks.deckPrintings,
}
