/** Everything the web pages can ask for, through react-query. The answers come from the phone itself (src/phone). */
import * as cards from '../phone/catalog'
import * as collection from '../phone/collection'
import * as orders from '../phone/orders'
import { status, theShell } from '../phone/shell'

export const api = {
  status,
  updateState: () => theShell().updateState(),
  importPrices: () => theShell().importPrices(),
  update: (what: 'needed' | 'everything') => theShell().update(what),

  cardData: cards.cardData,
  cardDataProducts: cards.cardDataProducts,

  pending: collection.pending,
  acceptPending: collection.acceptPending,
  declinePending: collection.declinePending,

  orders: orders.orders,
  order: orders.order,
  setOrderStatus: orders.setOrderStatus,
  files: orders.files,
  importOrders: orders.importOrders,

  saveBackup: () => theShell().saveBackup(),
  openBackup: () => theShell().openBackup(),
  restoreBackup: () => theShell().restoreBackup(),
}
