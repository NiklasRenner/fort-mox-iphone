-- The card catalogue: everything here can be downloaded or worked out again, and holds nothing of yours.
-- Same tables and columns as the desktop app, so both can be compared row by row.
CREATE TABLE IF NOT EXISTS app_state (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS card_search (
    id_product     INTEGER PRIMARY KEY,
    printing_key   TEXT    NOT NULL,
    listing_rank   INTEGER NOT NULL,
    oracle_id      TEXT,
    name           TEXT    NOT NULL,
    set_code       TEXT,
    set_name       TEXT,
    rarity         TEXT,
    released_at    TEXT,
    has_image      INTEGER NOT NULL,
    link_certain   INTEGER NOT NULL,
    type_line      TEXT,
    oracle_text    TEXT,
    cmc            REAL,
    colors         TEXT,
    color_identity TEXT,
    game_changer   INTEGER,
    legalities     TEXT
   , flavor_name TEXT, card_rank INTEGER, price INTEGER, price_rank INTEGER);
CREATE TABLE IF NOT EXISTS card_tag (
    tag       TEXT NOT NULL,
    oracle_id TEXT NOT NULL,
    PRIMARY KEY (tag, oracle_id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS cm_expansion (
    id_expansion     INTEGER PRIMARY KEY,
    name             TEXT,
    anchor_set_code  TEXT,
    anchor_set_name  TEXT,
    anchor_method    TEXT,
    coverage         REAL,
    products         INTEGER NOT NULL,
    exact            INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS cm_product (
    id_product    INTEGER PRIMARY KEY,
    name          TEXT    NOT NULL,
    id_expansion  INTEGER,
    id_metacard   INTEGER,
    date_added    TEXT
);
CREATE TABLE IF NOT EXISTS current_price (
    id_product      INTEGER PRIMARY KEY,
    trend           INTEGER, trend_foil      INTEGER,
    low             INTEGER, low_foil        INTEGER,
    avg7            INTEGER, avg7_foil       INTEGER,
    trend_prev      INTEGER, trend_foil_prev INTEGER,
    price           INTEGER
   , value           INTEGER, value_foil      INTEGER, value_prev      INTEGER, value_foil_prev INTEGER) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS price_evidence (
    id_product  INTEGER PRIMARY KEY,
    has_nonfoil INTEGER NOT NULL,
    has_foil    INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS price_point (
    id_product  INTEGER NOT NULL,
    guide_date  TEXT    NOT NULL,
    low         INTEGER, trend      INTEGER, avg      INTEGER,
    avg1        INTEGER, avg7       INTEGER, avg30    INTEGER,
    low_foil    INTEGER, trend_foil INTEGER, avg_foil INTEGER,
    avg1_foil   INTEGER, avg7_foil  INTEGER, avg30_foil INTEGER,
    PRIMARY KEY (id_product, guide_date)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS price_snapshot (
    guide_date      TEXT PRIMARY KEY,
    created_at      TEXT NOT NULL,
    source_file_id  INTEGER NOT NULL,
    product_count   INTEGER NOT NULL
);
-- Prices of every listing further back: the first guide of each week, for good. `guide` is its day, counted from 1970.
CREATE TABLE IF NOT EXISTS past_guide (
    guide      INTEGER PRIMARY KEY,
    guide_date TEXT    NOT NULL UNIQUE,
    whole      INTEGER NOT NULL            -- 0: read for your own file only (price_history)
);
CREATE TABLE IF NOT EXISTS past_price (
    guide      INTEGER NOT NULL,
    id_product INTEGER NOT NULL,
    low        INTEGER, trend INTEGER, low_foil INTEGER, trend_foil INTEGER,
    PRIMARY KEY (guide, id_product)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS product (
    id_product        INTEGER PRIMARY KEY,
    name              TEXT NOT NULL,
    set_name          TEXT,
    set_code          TEXT,
    collector_number  TEXT,
    rarity            TEXT,
    released_at       TEXT,
    oracle_id         TEXT,
    scryfall_id       TEXT,
    match_type        TEXT NOT NULL,
    image_normal      TEXT,
    image_art_crop    TEXT,
    is_mtg            INTEGER NOT NULL
   , hidden INTEGER NOT NULL DEFAULT 0, link_method TEXT, link_note TEXT, id_expansion INTEGER, finishes TEXT, foil_only INTEGER NOT NULL DEFAULT 0, link_certain INTEGER NOT NULL DEFAULT 0, printing_id TEXT, finish TEXT, match_name TEXT, base_name TEXT, version INTEGER, token INTEGER, kind TEXT, foil_treatment TEXT, image_back TEXT, artist TEXT);
CREATE TABLE IF NOT EXISTS scryfall_card (
    id               TEXT PRIMARY KEY,
    oracle_id        TEXT,
    cardmarket_id    INTEGER,
    name             TEXT NOT NULL,
    set_code         TEXT NOT NULL,
    set_name         TEXT NOT NULL,
    collector_number TEXT NOT NULL,
    rarity           TEXT,
    released_at      TEXT,
    mana_cost        TEXT,
    type_line        TEXT,
    oracle_text      TEXT,
    flavor_text      TEXT,
    artist           TEXT,
    image_normal     TEXT,
    image_large      TEXT,
    image_art_crop   TEXT,
    image_back       TEXT,
    finishes         TEXT,
    frame_effects    TEXT,
    promo            INTEGER NOT NULL DEFAULT 0,
    full_art         INTEGER NOT NULL DEFAULT 0,
    scryfall_uri     TEXT,
    cardmarket_uri   TEXT
   , layout TEXT, digital INTEGER NOT NULL DEFAULT 0, border_color TEXT, match_name TEXT, kind TEXT, promo_types TEXT, foil_treatment TEXT, card_back_id TEXT, cmc REAL, colors TEXT, game_changer INTEGER, legalities TEXT, color_identity TEXT, flavor_name TEXT, stats TEXT, image_jpeg TEXT, image_back_jpeg TEXT, illustration_id TEXT, illustration_back_id TEXT, row_hash INTEGER);
CREATE INDEX IF NOT EXISTS card_tag_oracle ON card_tag (oracle_id);
CREATE INDEX IF NOT EXISTS idx_card_search_oracle ON card_search(oracle_id);
CREATE INDEX IF NOT EXISTS idx_price_point_date ON price_point(guide_date);
CREATE INDEX IF NOT EXISTS idx_product_name ON product(name COLLATE NOCASE);
CREATE INDEX IF NOT EXISTS idx_product_oracle ON product(oracle_id);
CREATE INDEX IF NOT EXISTS idx_product_printing ON product(printing_id);
CREATE INDEX IF NOT EXISTS idx_product_scryfall ON product(scryfall_id);
CREATE INDEX IF NOT EXISTS idx_scry_cardmarket ON scryfall_card(cardmarket_id);
CREATE INDEX IF NOT EXISTS idx_scry_name ON scryfall_card(name COLLATE NOCASE);
CREATE INDEX IF NOT EXISTS idx_scry_oracle ON scryfall_card(oracle_id);
CREATE INDEX IF NOT EXISTS idx_scry_set_number ON scryfall_card(set_code, collector_number);
CREATE INDEX IF NOT EXISTS idx_scryfall_match_name ON scryfall_card(match_name);
-- What each side or part of a card says, for cards with more than one: two sides, two halves, a creature with a spell.
CREATE TABLE IF NOT EXISTS card_face (
    card_id     TEXT NOT NULL,
    place       INTEGER NOT NULL,
    name        TEXT,
    flavor_name TEXT,
    mana_cost   TEXT,
    type_line   TEXT,
    stats       TEXT,
    oracle_text TEXT,
    flavor_text TEXT,
    PRIMARY KEY (card_id, place)
) WITHOUT ROWID;
-- a phone from before this table reads Scryfall's cards once more, the next time it looks for new ones
DELETE FROM app_state WHERE key = 'cards.made' AND NOT EXISTS (SELECT 1 FROM card_face);
