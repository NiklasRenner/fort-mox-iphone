-- Everything of yours. Card updates only ever read this file; the catalogue beside it can be rebuilt, this can't.

-- One row per physical card. `id` is random and permanent, so two phones can later merge their lists; `no` is this phone's
-- own number. A card you remove is marked gone rather than erased, so that a merge doesn't bring it back.
CREATE TABLE IF NOT EXISTS copy (
    no                INTEGER PRIMARY KEY AUTOINCREMENT,
    id                TEXT    NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(10)))),
    id_product        INTEGER NOT NULL,
    foil              INTEGER NOT NULL DEFAULT 0,
    condition         TEXT    NOT NULL,
    language          TEXT,
    unit_price_cents  INTEGER,
    acquired_on       TEXT    NOT NULL,
    source_order_line INTEGER REFERENCES order_line(id),
    note              TEXT,
    added_at          TEXT    NOT NULL,
    for_trade         INTEGER NOT NULL DEFAULT 0,
    off_list          INTEGER NOT NULL DEFAULT 0,
    gone_at           TEXT
);
CREATE INDEX IF NOT EXISTS copy_product ON copy(id_product);
CREATE INDEX IF NOT EXISTS copy_line ON copy(source_order_line);

-- As the desktop app's table of the same name: the cards in your collection, each copy on a row of its own.
CREATE VIEW IF NOT EXISTS collection_item AS
SELECT no AS id, id_product, 1 AS quantity, foil, condition, language, unit_price_cents, acquired_on, source_order_line, note,
       added_at
FROM copy WHERE gone_at IS NULL;

CREATE TABLE IF NOT EXISTS source_file (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    fingerprint TEXT    NOT NULL UNIQUE,
    file_name   TEXT    NOT NULL,
    kind        TEXT    NOT NULL,
    size_bytes  INTEGER NOT NULL,
    imported_at TEXT    NOT NULL,
    summary     TEXT
);
-- Orders without the seller: the app has no use for other people's names.
CREATE TABLE IF NOT EXISTS purchase_order (
    order_id          TEXT PRIMARY KEY,
    source_file_id    INTEGER NOT NULL REFERENCES source_file(id),
    purchased_at      TEXT NOT NULL,
    article_count     INTEGER NOT NULL,
    merchandise_cents INTEGER NOT NULL,
    shipping_cents    INTEGER NOT NULL,
    fee_cents         INTEGER NOT NULL,
    total_cents       INTEGER NOT NULL,
    currency          TEXT NOT NULL,
    status            TEXT,
    status_note       TEXT,
    status_at         TEXT
);
CREATE TABLE IF NOT EXISTS order_line (
    id                INTEGER PRIMARY KEY AUTOINCREMENT,
    order_id          TEXT    NOT NULL REFERENCES purchase_order(order_id),
    line_no           INTEGER NOT NULL,
    id_product        INTEGER NOT NULL,
    quantity          INTEGER NOT NULL,
    name              TEXT    NOT NULL,
    expansion         TEXT,
    collector_number  TEXT,
    rarity            TEXT,
    condition         TEXT,
    language          TEXT,
    foil              INTEGER NOT NULL DEFAULT 0,
    signed            INTEGER NOT NULL DEFAULT 0,
    altered           INTEGER NOT NULL DEFAULT 0,
    unit_price_cents  INTEGER NOT NULL,
    kind              TEXT    NOT NULL,
    raw_description   TEXT    NOT NULL,
    collection_status TEXT,
    UNIQUE (order_id, line_no)
);
CREATE INDEX IF NOT EXISTS order_line_product ON order_line(id_product);

-- Which bought card a copy is. `key` says so without telling where or when you bought it: it stands in the cloud backup, the orders
-- don't. So the same order read on two phones, or again later, gives the same cards and not new ones, also after you removed them.
-- `status` is that of the order, for a phone that doesn't have it.
CREATE TABLE IF NOT EXISTS copy_order (
    copy_no INTEGER PRIMARY KEY REFERENCES copy(no) ON DELETE CASCADE,
    key     TEXT NOT NULL UNIQUE,
    status  TEXT
);
CREATE TRIGGER IF NOT EXISTS order_tells_copies AFTER UPDATE OF status ON purchase_order
BEGIN UPDATE copy_order SET status = NEW.status WHERE copy_no IN (SELECT c.no FROM copy c JOIN order_line l ON l.id = c.source_order_line WHERE l.order_id = NEW.order_id); END;

-- Every single card you bought, with its key. Made only of what Cardmarket will always say of an order, and a number for equal ones.
-- Never change this: keys that are in a backup would no longer fit. sha256 is in Core/catalog/sha256.h.
CREATE VIEW IF NOT EXISTS bought_copy AS
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < (SELECT MAX(quantity) FROM order_line))
SELECT l.id AS order_line, l.order_id, n.i AS nr,
       SUBSTR(sha256(l.order_id || '|' || l.id_product || '|' || l.foil || '|' || COALESCE(l.condition, '') || '|' || l.unit_price_cents || '|'
           || ROW_NUMBER() OVER (PARTITION BY l.order_id, l.id_product, l.foil, l.condition, l.unit_price_cents ORDER BY l.line_no, n.i)), 1, 32) AS key
FROM order_line l JOIN n ON n.i <= l.quantity WHERE l.kind = 'SINGLE';

-- What you own: the collection without the cards of refunded orders and orders that never came.
DROP VIEW IF EXISTS owned_item;
CREATE VIEW owned_item AS
SELECT ci.* FROM collection_item ci
WHERE NOT EXISTS (SELECT 1 FROM copy_order k WHERE k.copy_no = ci.id AND k.status IS NOT NULL)
  AND (ci.source_order_line IS NULL
   OR NOT EXISTS (SELECT 1 FROM order_line l JOIN purchase_order o ON o.order_id = l.order_id
                  WHERE l.id = ci.source_order_line AND o.status IS NOT NULL));

-- Your collections: every card is in exactly one of them. A card without a row in copy_place is in the first, so there is always
-- one. `cover` is the card whose art lies behind its page.
CREATE TABLE IF NOT EXISTS collection (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    uid        TEXT    NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(10)))),
    name       TEXT    NOT NULL,
    cover      INTEGER,
    created_at TEXT    NOT NULL
);
CREATE TABLE IF NOT EXISTS copy_place (
    copy_no       INTEGER PRIMARY KEY REFERENCES copy(no) ON DELETE CASCADE,
    collection_id INTEGER NOT NULL REFERENCES collection(id)
);
CREATE INDEX IF NOT EXISTS copy_place_collection ON copy_place(collection_id);
CREATE TRIGGER IF NOT EXISTS collection_stays BEFORE DELETE ON collection WHEN (SELECT COUNT(*) FROM collection) = 1 AND EXISTS (SELECT 1 FROM copy)
BEGIN SELECT RAISE(ABORT, 'Your cards need a collection to be in.'); END;

-- Lists of cards you want, or want to remember. They have nothing to do with what you own.
CREATE TABLE IF NOT EXISTS card_list (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    uid        TEXT    NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(10)))),
    name       TEXT    NOT NULL,
    cover      INTEGER,
    created_at TEXT    NOT NULL
);
CREATE TABLE IF NOT EXISTS list_card (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    list_id      INTEGER NOT NULL REFERENCES card_list(id) ON DELETE CASCADE,
    id_product   INTEGER NOT NULL,
    any_printing INTEGER NOT NULL DEFAULT 0,
    finish       TEXT    NOT NULL DEFAULT 'any',   -- any, nonfoil, foil or etched
    quantity     INTEGER NOT NULL CHECK (quantity > 0),
    added_at     TEXT    NOT NULL,
    UNIQUE (list_id, id_product, any_printing, finish)
);

CREATE TABLE IF NOT EXISTS deck (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    name        TEXT NOT NULL,
    format      TEXT NOT NULL DEFAULT 'commander',
    description TEXT,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS deck_card (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    deck_id     INTEGER NOT NULL REFERENCES deck(id) ON DELETE CASCADE,
    board       TEXT    NOT NULL,
    scryfall_id TEXT    NOT NULL,
    finish      TEXT    NOT NULL DEFAULT 'nonfoil',
    quantity    INTEGER NOT NULL CHECK (quantity > 0),
    added_at    TEXT    NOT NULL,
    UNIQUE (deck_id, board, scryfall_id, finish)
);
CREATE INDEX IF NOT EXISTS deck_card_deck ON deck_card(deck_id);

-- A name for a deck that is the same on all your phones, as collections and lists have in `uid`.
CREATE TABLE IF NOT EXISTS deck_uid (
    deck_id INTEGER PRIMARY KEY REFERENCES deck(id) ON DELETE CASCADE,
    uid     TEXT    NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(10))))
);
CREATE TRIGGER IF NOT EXISTS deck_gets_uid AFTER INSERT ON deck BEGIN INSERT INTO deck_uid (deck_id) VALUES (NEW.id); END;
INSERT INTO deck_uid (deck_id) SELECT id FROM deck WHERE id NOT IN (SELECT deck_id FROM deck_uid);

-- The printings you picked for a listing yourself.
CREATE TABLE IF NOT EXISTS link_override (
    id_product  INTEGER PRIMARY KEY,
    scryfall_id TEXT NOT NULL,
    note        TEXT,
    created_at  TEXT NOT NULL
);

-- Prices of cards you own, bought or have in a deck. Cardmarket only publishes today's, so these can't be fetched again.
CREATE TABLE IF NOT EXISTS price_history (
    id_product INTEGER NOT NULL,
    guide_date TEXT    NOT NULL,
    low        INTEGER, trend      INTEGER, avg      INTEGER, avg1      INTEGER, avg7      INTEGER, avg30      INTEGER,
    low_foil   INTEGER, trend_foil INTEGER, avg_foil INTEGER, avg1_foil INTEGER, avg7_foil INTEGER, avg30_foil INTEGER,
    PRIMARY KEY (id_product, guide_date)
) WITHOUT ROWID;

-- Cards the scanner has seen, waiting to be added to your collection. A session is one sitting, a deck for example. `uuid`
-- names the photo, which is kept while the card waits, and two weeks.
CREATE TABLE IF NOT EXISTS scan_session (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    name       TEXT NOT NULL,
    started_at TEXT NOT NULL,
    ended_at   TEXT
);
CREATE TABLE IF NOT EXISTS scan (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    uuid            TEXT NOT NULL UNIQUE,
    session_id      INTEGER REFERENCES scan_session(id) ON DELETE SET NULL,
    taken_at        TEXT NOT NULL,
    printing_id     TEXT,
    finish          TEXT,
    version_options TEXT,                             -- the printings it could be, while that is still to be picked
    state           TEXT NOT NULL DEFAULT 'pending',  -- see scan_moves
    copy_no         INTEGER REFERENCES copy(no)
);
CREATE INDEX IF NOT EXISTS scan_state ON scan(state);
CREATE INDEX IF NOT EXISTS scan_of_session ON scan(session_id);
-- A card the scanner didn't recognise: the printings it looks like, best first, and the name that was read on it.
CREATE TABLE IF NOT EXISTS scan_guess (
    scan_id   INTEGER PRIMARY KEY REFERENCES scan(id) ON DELETE CASCADE,
    printings TEXT,
    name      TEXT
);
-- Where cards of a session went, for the ones that had to be checked first and follow later.
CREATE TABLE IF NOT EXISTS session_place (
    session_id    INTEGER PRIMARY KEY REFERENCES scan_session(id) ON DELETE CASCADE,
    collection_id INTEGER REFERENCES collection(id) ON DELETE SET NULL,
    deck_id       INTEGER REFERENCES deck(id) ON DELETE SET NULL
);

-- new: photographed, the card isn't known yet; pending: waits to be added; added: is copy_no in the collection; skipped: you didn't
-- want it. These are the only ways from one to another, so a card can't be added twice or come back.
CREATE TRIGGER IF NOT EXISTS scan_moves BEFORE UPDATE OF state, copy_no ON scan
WHEN NOT (NEW.state = OLD.state AND NEW.copy_no IS OLD.copy_no
          OR OLD.state = 'new' AND NEW.state IN ('pending', 'skipped') AND NEW.copy_no IS NULL
          OR OLD.state = 'pending' AND NEW.state = 'skipped' AND NEW.copy_no IS NULL
          OR OLD.state = 'pending' AND NEW.state = 'added' AND NEW.copy_no IS NOT NULL)
BEGIN SELECT RAISE(ABORT, 'This scan is no longer waiting.'); END;

-- One session is open at most: a new one ends the one before.
CREATE TRIGGER IF NOT EXISTS session_starts AFTER INSERT ON scan_session WHEN NEW.ended_at IS NULL
BEGIN UPDATE scan_session SET ended_at = NEW.started_at WHERE ended_at IS NULL AND id <> NEW.id; END;
-- The same when you go on with an old one.
CREATE TRIGGER IF NOT EXISTS session_goes_on AFTER UPDATE OF ended_at ON scan_session WHEN NEW.ended_at IS NULL AND OLD.ended_at IS NOT NULL
BEGIN UPDATE scan_session SET ended_at = strftime('%Y-%m-%dT%H:%M:%SZ') WHERE ended_at IS NULL AND id <> NEW.id; END;
-- One without a name gets a number: one more than the highest that still has cards waiting.
CREATE TRIGGER IF NOT EXISTS session_gets_name AFTER INSERT ON scan_session WHEN NEW.name = ''
BEGIN UPDATE scan_session SET name = 'Session ' || (
    SELECT COALESCE(MAX(CAST(SUBSTR(s.name, 9) AS INTEGER)), 0) + 1 FROM scan_session s
    WHERE s.name GLOB 'Session [0-9]*' AND EXISTS (SELECT 1 FROM scan c WHERE c.session_id = s.id AND c.state IN ('new', 'pending')))
  WHERE id = NEW.id; END;
DROP TRIGGER IF EXISTS session_is_added;  -- web/src/phone/scans.ts ends a session when its cards are added

-- Every change the screens asked for, so that one sent twice is done once.
CREATE TABLE IF NOT EXISTS done_change (
    id      TEXT PRIMARY KEY,
    done_at TEXT NOT NULL,
    result  TEXT NOT NULL
) WITHOUT ROWID;

-- The cloud backup of this phone: `place` and `server`, see web/src/phone/cloud. `base` is the commit that both sides last had in common, `sent`
-- one on its way. Not in a backup file, and restoring one forgets base and sent: then nobody knows any more who changed what.
CREATE TABLE IF NOT EXISTS cloud (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
) WITHOUT ROWID;

-- What you own, with the collection each copy is in.
CREATE VIEW IF NOT EXISTS placed_item AS
SELECT o.*, COALESCE(p.collection_id, (SELECT MIN(id) FROM collection)) AS collection_id
FROM owned_item o LEFT JOIN copy_place p ON p.copy_no = o.id;

INSERT INTO collection (name, created_at) SELECT 'My collection', strftime('%Y-%m-%dT%H:%M:%SZ') WHERE NOT EXISTS (SELECT 1 FROM collection);
