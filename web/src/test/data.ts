import type { CardSummary, OrderLine, OrderSummary } from '../api/types'

// Made-up data for the page tests, as the rules answer. Each builder takes the fields a test cares about.

export function card(over: Partial<CardSummary> = {}): CardSummary {
  return {
    idProduct: 1, name: 'Sol Ring', setName: 'Commander Masters', setCode: 'cmm', collectorNumber: '410', rarity: 'uncommon',
    releasedAt: '2023-08-04', oracleId: 'oracle-ring', matchType: 'EXACT', imageNormal: null, imageArtCrop: null,
    trend: 120, trendFoil: 300, low: 100, lowFoil: 250, avg7: 118, avg7Foil: 290, trendPrev: 100, trendFoilPrev: 300,
    value: 120, valueFoil: 300, valuePrev: 100, valueFoilPrev: 300, linkMethod: 'CARDMARKET_ID', linkCertain: true,
    linkNote: 'Scryfall lists this exact Cardmarket product.', printingId: 'ring-cmm', finish: null, foilTreatment: null,
    imageBack: null, artist: 'Test Artist', ...over,
  }
}

export function orderLine(over: Partial<OrderLine> = {}): OrderLine {
  return {
    id: 31, orderId: '9001', lineNo: 1, idProduct: 1, quantity: 1, name: 'Sol Ring', expansion: 'Commander Masters',
    collectorNumber: '410', rarity: 'Uncommon', condition: 'NM', language: 'English', foil: false, unitPriceCents: 80,
    kind: 'SINGLE', collectionStatus: 'ADDED', purchasedAt: '2026-01-10', orderStatus: null, inCollection: 1, ...over,
  }
}

export function order(over: Partial<OrderSummary> = {}): OrderSummary {
  return {
    orderId: '9001', purchasedAt: '2026-01-10', articleCount: 2,
    merchandiseCents: 400, shippingCents: 150, feeCents: 10, totalCents: 560, sourceFile: 'orders.csv', status: null,
    statusNote: null, statusAt: null, collectionCards: 2, ...over,
  }
}
