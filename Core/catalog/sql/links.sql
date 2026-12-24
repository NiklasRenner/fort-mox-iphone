-- Ties every Cardmarket listing to a Scryfall printing (table product), strongest rule first. product.link_method and
-- link_note say how. The rules and their order are the desktop app's (docs/04-card-linking.md); the only difference is that
-- every choice here has a tie-break. Runs in one transaction. listing_*, foil_label: see names.h.

-- products: one row per Cardmarket listing we know of (product list, Scryfall's ids, your orders and collection)
DELETE FROM product;
INSERT INTO product (id_product, name, set_name, set_code, collector_number, rarity, released_at,
    oracle_id, scryfall_id, match_type, image_normal, image_art_crop, is_mtg, id_expansion,
    link_method, link_note)
SELECT ids.id_product,
       COALESCE(sc.name, ol.name, p.name),
       COALESCE(sc.set_name, ol.expansion),
       sc.set_code,
       COALESCE(sc.collector_number, ol.collector_number),
       COALESCE(sc.rarity, LOWER(ol.rarity)),
       sc.released_at,
       sc.oracle_id,
       sc.id,
       CASE WHEN sc.id IS NOT NULL THEN 'EXACT' ELSE 'NONE' END,
       sc.image_normal,
       sc.image_art_crop,
       CASE WHEN sc.id IS NOT NULL OR p.id_product IS NOT NULL OR lp.id_product IS NOT NULL THEN 1 ELSE 0 END,
       p.id_expansion,
       CASE WHEN sc.id IS NOT NULL THEN 'CARDMARKET_ID' ELSE 'NONE' END,
       CASE WHEN sc.id IS NOT NULL THEN 'Scryfall lists this exact Cardmarket product.' END
FROM (SELECT id_product FROM cm_product
      UNION SELECT cardmarket_id FROM scryfall_card WHERE cardmarket_id IS NOT NULL
      UNION SELECT id_product FROM order_line WHERE kind = 'SINGLE'
      UNION SELECT id_product FROM collection_item) ids
LEFT JOIN cm_product p ON p.id_product = ids.id_product
LEFT JOIN (SELECT cardmarket_id, MIN(id) AS id FROM scryfall_card
           WHERE cardmarket_id IS NOT NULL GROUP BY cardmarket_id) m ON m.cardmarket_id = ids.id_product
LEFT JOIN scryfall_card sc ON sc.id = m.id
LEFT JOIN (SELECT id_product, MAX(name) AS name, MAX(expansion) AS expansion,
                  MAX(collector_number) AS collector_number, MAX(rarity) AS rarity
           FROM order_line GROUP BY id_product) ol ON ol.id_product = ids.id_product
LEFT JOIN price_evidence lp ON lp.id_product = ids.id_product;

-- pins: printings you picked yourself win over everything (MANUAL)
UPDATE product SET scryfall_id = sc.id, oracle_id = sc.oracle_id, name = sc.name, set_name = sc.set_name,
       set_code = sc.set_code, collector_number = sc.collector_number, rarity = sc.rarity,
       released_at = sc.released_at, image_normal = sc.image_normal, image_art_crop = sc.image_art_crop,
       match_type = 'EXACT', link_method = 'MANUAL',
       link_note = 'You picked this printing' || COALESCE(': ' || o.note, '.')
FROM link_override o JOIN scryfall_card sc ON sc.id = o.scryfall_id
WHERE product.id_product = o.id_product;

-- names: what each name is compared by
UPDATE product SET match_name = listing_name(name), base_name = listing_base(name), version = listing_version(name),
       token = listing_is_token(name), kind = listing_kind(name);

-- anchors: the Scryfall set each Cardmarket expansion corresponds to. LINKED when its listings carry Scryfall's ids
-- (the most common set wins), else SAME_CARDS when 90% of its names (10 or more) are in one set it covers 30% of
DELETE FROM cm_expansion;
INSERT INTO cm_expansion (id_expansion, products, exact)
SELECT id_expansion, COUNT(*), SUM(link_method = 'CARDMARKET_ID') FROM product
WHERE id_expansion IS NOT NULL AND is_mtg = 1 GROUP BY id_expansion;
UPDATE cm_expansion SET anchor_set_code = x.set_code, anchor_set_name = x.set_name, anchor_method = 'LINKED',
       coverage = ROUND(x.n * 1.0 / cm_expansion.products, 3)
FROM (SELECT id_expansion, set_code, set_name, n FROM (
          SELECT id_expansion, set_code, set_name, COUNT(*) AS n,
                 ROW_NUMBER() OVER (PARTITION BY id_expansion ORDER BY COUNT(*) DESC, set_code) AS rn
          FROM product WHERE link_method = 'CARDMARKET_ID' AND id_expansion IS NOT NULL
          GROUP BY id_expansion, set_code, set_name)
      WHERE rn = 1) x
WHERE cm_expansion.id_expansion = x.id_expansion;
UPDATE cm_expansion SET name = x.expansion
FROM (SELECT id_expansion, expansion FROM (
          SELECT cp.id_expansion, l.expansion,
                 ROW_NUMBER() OVER (PARTITION BY cp.id_expansion ORDER BY COUNT(*) DESC, l.expansion) AS rn
          FROM order_line l JOIN cm_product cp ON cp.id_product = l.id_product
          WHERE l.expansion IS NOT NULL GROUP BY cp.id_expansion, l.expansion)
      WHERE rn = 1) x
WHERE cm_expansion.id_expansion = x.id_expansion;
DROP TABLE IF EXISTS temp.exp_names;
CREATE TEMP TABLE exp_names AS SELECT DISTINCT p.id_expansion, p.base_name AS lname
FROM product p JOIN cm_product cp ON cp.id_product = p.id_product
JOIN cm_expansion e ON e.id_expansion = p.id_expansion
WHERE e.anchor_method IS NULL;
DROP TABLE IF EXISTS temp.set_names;
CREATE TEMP TABLE set_names AS
SELECT DISTINCT set_code, match_name AS lname
FROM scryfall_card WHERE kind <> 'ART_SERIES' AND digital = 0;
CREATE INDEX temp.idx_set_names ON set_names(lname);
UPDATE cm_expansion SET anchor_set_code = x.set_code, anchor_set_name = x.set_name,
       anchor_method = 'SAME_CARDS', coverage = x.coverage
FROM (SELECT id_expansion, set_code, set_name, coverage FROM (
          SELECT o.id_expansion, o.set_code, st.set_name, ROUND(o.n * 1.0 / es.size, 3) AS coverage,
                 ROW_NUMBER() OVER (PARTITION BY o.id_expansion
                                    ORDER BY o.n * 1.0 / es.size DESC, st.released_at, o.set_code) AS rn
          FROM (SELECT en.id_expansion, sn.set_code, COUNT(*) AS n
                FROM exp_names en JOIN set_names sn ON sn.lname = en.lname
                GROUP BY en.id_expansion, sn.set_code) o
          JOIN (SELECT id_expansion, COUNT(*) AS size FROM exp_names GROUP BY id_expansion) es
               ON es.id_expansion = o.id_expansion
          JOIN (SELECT set_code, COUNT(*) AS size FROM set_names GROUP BY set_code) ss ON ss.set_code = o.set_code
          JOIN (SELECT set_code, MIN(set_name) AS set_name, MIN(released_at) AS released_at
                FROM scryfall_card GROUP BY set_code) st ON st.set_code = o.set_code
          WHERE es.size >= 10 AND o.n >= 0.9 * es.size AND o.n >= 0.3 * ss.size)
      WHERE rn = 1) x
WHERE cm_expansion.id_expansion = x.id_expansion;
DROP TABLE temp.exp_names;
DROP TABLE temp.set_names;

-- stray ids: Scryfall gives a few printings the id of a gold-bordered World Championship listing; take those back
DROP TABLE IF EXISTS temp.stray;
CREATE TEMP TABLE stray AS
SELECT p.id_product, p.id_expansion, sc.id AS scryfall_id, sc.set_name, sc.collector_number
FROM product p
JOIN cm_expansion e ON e.id_expansion = p.id_expansion AND e.anchor_method = 'LINKED'
JOIN scryfall_card sc ON sc.id = p.scryfall_id
WHERE p.link_method = 'CARDMARKET_ID' AND sc.set_code <> e.anchor_set_code
  AND COALESCE(sc.border_color, '') <> 'gold'
  AND e.anchor_set_code IN (SELECT set_code FROM scryfall_card GROUP BY set_code
                            HAVING MIN(COALESCE(border_color, '')) = 'gold' AND MAX(border_color) = 'gold');
UPDATE product SET scryfall_id = NULL, oracle_id = NULL, set_code = NULL, set_name = NULL, released_at = NULL,
       image_normal = NULL, image_art_crop = NULL, match_type = 'NONE', link_method = 'NONE', link_note = NULL,
       collector_number = (SELECT MAX(l.collector_number) FROM order_line l WHERE l.id_product = product.id_product),
       rarity = (SELECT LOWER(MAX(l.rarity)) FROM order_line l WHERE l.id_product = product.id_product)
WHERE id_product IN (SELECT id_product FROM stray);
UPDATE cm_expansion SET exact = exact - (SELECT COUNT(*) FROM stray s WHERE s.id_expansion = cm_expansion.id_expansion)
WHERE id_expansion IN (SELECT id_expansion FROM stray);

-- by name: the listings without an id
DROP TABLE IF EXISTS temp.sf;
CREATE TEMP TABLE sf AS
SELECT id, oracle_id, set_code, set_name, collector_number, rarity, image_normal, image_art_crop,
       digital, promo, border_color, frame_effects, full_art, released_at,
       match_name AS lname, kind = 'TOKEN' AS is_token
FROM scryfall_card WHERE kind <> 'ART_SERIES';
CREATE INDEX temp.idx_sf_name ON sf(lname, is_token);
DROP TABLE IF EXISTS temp.pend;
CREATE TEMP TABLE pend AS SELECT id_product AS pid, id_expansion AS pexp, collector_number AS pnum,
       version AS pver, match_name AS plname, token AS ptoken
FROM product WHERE match_type = 'NONE' AND is_mtg = 1;
CREATE INDEX temp.idx_pend ON pend(pid);

-- the collector number from an order file and the name fit one printing in the set (SAME_NUMBER)
DROP TABLE IF EXISTS temp.by_number;
CREATE TEMP TABLE by_number AS
SELECT pend.pid, MIN(sf.id) AS id, COUNT(*) AS n, MIN(sf.collector_number) AS collector_number,
       MIN(pend.pnum) AS pnum
FROM pend
JOIN cm_expansion e ON e.id_expansion = pend.pexp AND e.anchor_method = 'LINKED'
JOIN sf ON sf.lname = pend.plname AND sf.is_token = pend.ptoken
       AND sf.set_code IN (e.anchor_set_code, 't' || e.anchor_set_code)
       AND (sf.collector_number = pend.pnum OR sf.collector_number LIKE '%-' || pend.pnum)
WHERE pend.pnum IS NOT NULL AND pend.pnum <> ''
GROUP BY pend.pid HAVING COUNT(*) = 1;
UPDATE product SET match_type = 'EXACT', scryfall_id = sc.id, oracle_id = sc.oracle_id,
       set_name = sc.set_name, set_code = sc.set_code, collector_number = sc.collector_number,
       rarity = sc.rarity, released_at = sc.released_at,
       image_normal = sc.image_normal, image_art_crop = sc.image_art_crop, link_method = 'SAME_NUMBER',
       link_note = 'Cardmarket numbers this #' || b.pnum || ', and that is ' || sc.set_name || ' #'
           || sc.collector_number || ' on Scryfall. Cardmarket sells it as a separate product'
           || CASE WHEN ',' || COALESCE(sc.finishes, '') || ',' LIKE '%,etched,%'
                   THEN ', most likely the etched foil (Scryfall keeps one printing with finishes: '
                        || REPLACE(sc.finishes, ',', ', ') || ').'
                   ELSE ' (often a different foil treatment or a reprint run of the same card).' END
           || ' Prices are for this product.'
FROM by_number b JOIN scryfall_card sc ON sc.id = b.id
WHERE product.id_product = b.pid;
DELETE FROM pend WHERE pid IN (SELECT pid FROM by_number);
DROP TABLE temp.by_number;

-- the same card in the set (SAME_SET), or in the set the expansion copies (TWIN_SET). (V.n) is the n-th by number
DROP TABLE IF EXISTS temp.best_in_set;
CREATE TEMP TABLE best_in_set AS
SELECT pid, id, anchor_method, anchor_name, coverage, set_code, set_name, collector_number, rarity,
       released_at, oracle_id, image_normal, image_art_crop, pexp FROM (
    SELECT c.*, ROW_NUMBER() OVER (PARTITION BY pid ORDER BY
               CASE WHEN pver IS NULL THEN 0 ELSE ABS(vrank - pver) END, image_normal IS NULL, digital, promo,
COALESCE(border_color, 'black') <> 'black',
COALESCE(frame_effects, '') LIKE '%showcase%' OR COALESCE(frame_effects, '') LIKE '%extendedart%'
    OR COALESCE(frame_effects, '') LIKE '%inverted%' OR COALESCE(frame_effects, '') LIKE '%etched%',
full_art,
released_at DESC, CAST(collector_number AS INTEGER), collector_number, id) AS rn
    FROM (SELECT pend.pid, pend.pver, pend.pexp, e.anchor_method, e.anchor_set_name AS anchor_name, e.coverage,
                 sf.*, ROW_NUMBER() OVER (PARTITION BY pend.pid
                     ORDER BY CAST(sf.collector_number AS INTEGER), sf.collector_number) AS vrank
          FROM pend
          JOIN cm_expansion e ON e.id_expansion = pend.pexp AND e.anchor_set_code IS NOT NULL
          JOIN sf ON sf.lname = pend.plname AND sf.is_token = pend.ptoken
                 AND sf.set_code IN (e.anchor_set_code, 't' || e.anchor_set_code)) c)
WHERE rn = 1;
UPDATE product SET match_type = 'NAME', scryfall_id = b.id, oracle_id = b.oracle_id,
       image_normal = b.image_normal, image_art_crop = b.image_art_crop, rarity = COALESCE(product.rarity, b.rarity),
       set_name = CASE WHEN b.anchor_method = 'LINKED' THEN b.set_name ELSE product.set_name END,
       set_code = CASE WHEN b.anchor_method = 'LINKED' THEN b.set_code END,
       released_at = CASE WHEN b.anchor_method = 'LINKED' THEN b.released_at END,
       link_method = CASE WHEN b.anchor_method = 'LINKED' THEN 'SAME_SET' ELSE 'TWIN_SET' END,
       link_note = CASE WHEN b.anchor_method = 'LINKED'
           THEN 'Same card in ' || b.anchor_name || ', but Scryfall doesn''t list this exact Cardmarket '
                || 'product (usually a promo or special version). Art from ' || b.set_name || ' #' || b.collector_number || '.'
           ELSE 'Cardmarket set #' || b.pexp || ' has the same cards as ' || b.anchor_name || ' ('
                || CAST(ROUND(b.coverage * 100) AS INTEGER) || '% of its names) but Scryfall has no such set, '
                || 'so it''s most likely a foreign-language or alternate-border printing. Art from '
                || b.set_name || ' #' || b.collector_number || '.' END
FROM best_in_set b WHERE product.id_product = b.pid;
DELETE FROM pend WHERE pid IN (SELECT pid FROM best_in_set);
DROP TABLE temp.best_in_set;

-- only the name fits: the card's regular printing (NAME_ONLY)
DROP TABLE IF EXISTS temp.best_by_name;
CREATE TEMP TABLE best_by_name AS
SELECT lname, is_token, id, oracle_id, image_normal, image_art_crop, set_name, collector_number, rarity FROM (
    SELECT sf.*, ROW_NUMBER() OVER (PARTITION BY lname, is_token ORDER BY image_normal IS NULL, digital, promo,
COALESCE(border_color, 'black') <> 'black',
COALESCE(frame_effects, '') LIKE '%showcase%' OR COALESCE(frame_effects, '') LIKE '%extendedart%'
    OR COALESCE(frame_effects, '') LIKE '%inverted%' OR COALESCE(frame_effects, '') LIKE '%etched%',
full_art,
released_at DESC, CAST(collector_number AS INTEGER), collector_number, id) AS rn
    FROM sf)
WHERE rn = 1;
CREATE UNIQUE INDEX temp.idx_best_by_name ON best_by_name(lname, is_token);
UPDATE product SET match_type = 'NAME', scryfall_id = b.id, oracle_id = b.oracle_id,
       image_normal = b.image_normal, image_art_crop = b.image_art_crop, rarity = COALESCE(product.rarity, b.rarity),
       link_method = 'NAME_ONLY',
       link_note = 'Only the name matched: this Cardmarket expansion couldn''t be tied to a Scryfall set. '
                   || 'Art from the card''s regular printing (' || b.set_name || ' #' || b.collector_number || ').'
FROM pend JOIN best_by_name b ON b.lname = pend.plname AND b.is_token = pend.ptoken
WHERE product.id_product = pend.pid;
UPDATE product SET link_note = 'No Scryfall card has this name.'
WHERE link_method = 'NONE' AND is_mtg = 1;
DROP TABLE temp.best_by_name;
DROP TABLE IF EXISTS temp.sf;
DROP TABLE IF EXISTS temp.pend;

-- freed printings: listings of the name take the printings that stray ids left over, in order (FREED_PRINTING)
DROP TABLE IF EXISTS temp.free;
CREATE TEMP TABLE free AS
SELECT sc.id, sc.set_code, sc.match_name AS lname,
       ROW_NUMBER() OVER w AS rn, COUNT(*) OVER (PARTITION BY sc.set_code, sc.match_name) AS n
FROM (SELECT DISTINCT f.set_code, f.match_name FROM stray s JOIN scryfall_card f ON f.id = s.scryfall_id) fn
CROSS JOIN scryfall_card sc ON sc.set_code = fn.set_code AND sc.match_name = fn.match_name
WHERE sc.kind <> 'ART_SERIES' AND sc.digital = 0
  AND sc.id NOT IN (SELECT scryfall_id FROM product WHERE scryfall_id IS NOT NULL
                    AND link_method IN ('CARDMARKET_ID', 'MANUAL', 'SAME_NUMBER'))
WINDOW w AS (PARTITION BY sc.set_code, sc.match_name
             ORDER BY CAST(sc.collector_number AS INTEGER), sc.collector_number);
DROP TABLE IF EXISTS temp.waiting;
CREATE TEMP TABLE waiting AS
SELECT p.id_product, e.anchor_set_code AS set_code, p.match_name AS lname,
       ROW_NUMBER() OVER w AS rn, COUNT(*) OVER (PARTITION BY e.anchor_set_code, p.match_name) AS n,
       MIN(p.id_expansion) OVER (PARTITION BY e.anchor_set_code, p.match_name)
           = MAX(p.id_expansion) OVER (PARTITION BY e.anchor_set_code, p.match_name) AS one_expansion
FROM product p JOIN cm_expansion e ON e.id_expansion = p.id_expansion AND e.anchor_method = 'LINKED'
WHERE p.link_method = 'SAME_SET' AND p.version IS NULL AND p.token = 0
  AND EXISTS (SELECT 1 FROM free f WHERE f.set_code = e.anchor_set_code AND f.lname = p.match_name)
WINDOW w AS (PARTITION BY e.anchor_set_code, p.match_name ORDER BY p.id_product);
UPDATE product SET scryfall_id = sc.id, oracle_id = sc.oracle_id, name = sc.name, set_name = sc.set_name,
       set_code = sc.set_code, collector_number = sc.collector_number, rarity = sc.rarity,
       released_at = sc.released_at, image_normal = sc.image_normal, image_art_crop = sc.image_art_crop,
       match_type = 'EXACT', link_method = 'FREED_PRINTING',
       link_note = 'Scryfall gives the Cardmarket id of some ' || sc.name || ' printings in ' || sc.set_name
           || ' to listings in another expansion by mistake. The ' || w.n || ' listings of ' || sc.name
           || ' here without an id take the ' || w.n || ' printings left over, in Cardmarket''s product order'
           || CASE WHEN w.n > 1 THEN ' (which listing is which printing is a best guess).' ELSE '.' END
FROM waiting w
JOIN free f ON f.set_code = w.set_code AND f.lname = w.lname AND f.rn = w.rn AND f.n = w.n
JOIN scryfall_card sc ON sc.id = f.id
WHERE product.id_product = w.id_product AND w.one_expansion;
DROP TABLE temp.free;
DROP TABLE temp.waiting;

-- set names: Cardmarket's own name, else the anchor set's
UPDATE product SET set_name = CASE WHEN e.anchor_method = 'SAME_CARDS' AND e.name IS NULL
                                   THEN e.anchor_set_name || ' (other printing)'
                                   ELSE COALESCE(e.name, e.anchor_set_name) END
FROM cm_expansion e
WHERE product.id_expansion = e.id_expansion AND product.set_name IS NULL;
UPDATE product SET hidden = 1
WHERE kind = 'ART_SERIES' OR set_name LIKE '%Art Series%'
   OR scryfall_id IN (SELECT id FROM scryfall_card WHERE kind = 'ART_SERIES');

-- other listings: a second listing of the set's only printing of that name (OTHER_LISTING)
DROP TABLE IF EXISTS temp.claimed;
CREATE TEMP TABLE claimed AS SELECT DISTINCT scryfall_id, id_expansion FROM product
WHERE link_method = 'CARDMARKET_ID' AND id_expansion IS NOT NULL;
CREATE INDEX temp.idx_claimed ON claimed(scryfall_id, id_expansion);
DROP TABLE IF EXISTS temp.name_count;
CREATE TEMP TABLE name_count AS SELECT set_code, match_name AS lname, COUNT(*) AS n FROM scryfall_card
WHERE kind <> 'ART_SERIES' GROUP BY set_code, match_name;
CREATE INDEX temp.idx_name_count ON name_count(set_code, lname);
UPDATE product SET link_method = 'OTHER_LISTING', match_type = 'EXACT',
       link_note = 'Scryfall has one ' || product.name || ' in ' || product.set_name || ' (#' || product.collector_number
           || ') and it already belongs to another Cardmarket listing in this expansion. Cardmarket sells that printing '
           || 'more than once (a stamp, foil treatment or similar), so this is the same card and art. Prices are for this product.'
FROM scryfall_card me
JOIN name_count nc ON nc.set_code = me.set_code AND nc.lname = me.match_name AND nc.n = 1
WHERE product.link_method = 'SAME_SET' AND me.id = product.scryfall_id
  AND EXISTS (SELECT 1 FROM claimed c WHERE c.scryfall_id = product.scryfall_id
              AND c.id_expansion = product.id_expansion);
DROP TABLE temp.claimed;
DROP TABLE temp.name_count;

-- the same across every set the expansion covers
DROP TABLE IF EXISTS temp.lsets;
CREATE TEMP TABLE lsets AS SELECT id_expansion, set_code FROM product
WHERE link_method = 'CARDMARKET_ID' AND id_expansion IS NOT NULL
GROUP BY id_expansion, set_code HAVING COUNT(*) >= 3
UNION SELECT id_expansion, anchor_set_code FROM cm_expansion WHERE anchor_method = 'LINKED';
CREATE INDEX temp.idx_lsets ON lsets(id_expansion);
DROP TABLE IF EXISTS temp.sfn;
CREATE TEMP TABLE sfn AS SELECT id, set_code, cardmarket_id, match_name AS lname
FROM scryfall_card WHERE kind <> 'ART_SERIES' AND digital = 0;
CREATE INDEX temp.idx_sfn ON sfn(lname, set_code);
DROP TABLE IF EXISTS temp.other;
CREATE TEMP TABLE other AS SELECT p.id_product AS pid, MIN(f.id) AS sid, MIN(f.cardmarket_id) AS cmid, COUNT(*) AS n FROM product p JOIN lsets l ON l.id_expansion = p.id_expansion JOIN sfn f ON f.set_code = l.set_code AND f.lname = p.base_name WHERE p.link_method IN ('SAME_SET', 'NAME_ONLY') GROUP BY p.id_product HAVING COUNT(*) = 1;
UPDATE product SET link_method = 'OTHER_LISTING', match_type = 'EXACT', scryfall_id = sc.id, oracle_id = sc.oracle_id,
       set_name = sc.set_name, set_code = sc.set_code, collector_number = sc.collector_number,
       rarity = COALESCE(product.rarity, sc.rarity), released_at = sc.released_at,
       image_normal = sc.image_normal, image_art_crop = sc.image_art_crop,
       link_note = 'Scryfall has one ' || sc.name || ' in the sets this Cardmarket expansion covers ('
           || sc.set_name || ' #' || sc.collector_number || '), and it already belongs to another Cardmarket '
           || 'listing in this expansion. Cardmarket sells that printing more than once (a stamp, foil '
           || 'treatment or similar), so this is the same card and art. Prices are for this product.'
FROM other o
JOIN scryfall_card sc ON sc.id = o.sid
JOIN product sib ON sib.id_product = o.cmid AND sib.link_method = 'CARDMARKET_ID'
WHERE product.id_product = o.pid AND sib.id_expansion = product.id_expansion;
DROP TABLE temp.other;
DROP TABLE temp.sfn;
DROP TABLE temp.lsets;

-- special foils: the Extras expansions sell a regular card's ripple or surge foil as its own listing
UPDATE product SET link_method = 'SPECIAL_FOIL', match_type = 'EXACT',
       finish = COALESCE(sc.foil_treatment, 'foil'), finishes = 'foil',
       link_note = 'The ' || foil_label(sc.foil_treatment) || ' of ' || product.set_name || ' #' || product.collector_number
           || ': Cardmarket sells it as its own listing (only ever priced as foil), next to the regular '
           || 'card''s listing. Scryfall has one printing for both. Prices are for this product.'
FROM scryfall_card sc
WHERE sc.id = product.scryfall_id
  AND product.link_method = 'SAME_SET' AND product.set_code IN ('m3c', 'fic', 'msc') AND product.hidden = 0
  AND EXISTS (SELECT 1 FROM price_evidence pp WHERE pp.id_product = product.id_product AND pp.has_foil)
  AND NOT EXISTS (SELECT 1 FROM price_evidence pp WHERE pp.id_product = product.id_product AND pp.has_nonfoil)
  AND product.scryfall_id IN (SELECT scryfall_id FROM product
                              WHERE link_method = 'CARDMARKET_ID' AND set_code IN ('m3c', 'fic', 'msc'));

-- foils that Scryfall lists as their own printing, numbered with a star
DROP TABLE IF EXISTS temp.starred;
CREATE TEMP TABLE starred AS
WITH priced AS (
    SELECT p.id_product AS pid, p.id_expansion AS exp, p.base_name AS bn, p.link_method AS m,
           MAX(pp.has_nonfoil) AS n, MAX(pp.has_foil) AS f
    FROM product p JOIN price_evidence pp ON pp.id_product = p.id_product
    WHERE p.hidden = 0 AND p.is_mtg = 1 GROUP BY p.id_product)
SELECT u.pid, MIN(sc.id) AS sid FROM priced u
JOIN cm_expansion e ON e.id_expansion = u.exp
JOIN scryfall_card sc ON sc.set_code = e.anchor_set_code AND sc.match_name = u.bn
     AND sc.finishes = 'foil' AND sc.collector_number LIKE '%★'
     AND NOT EXISTS (SELECT 1 FROM product o WHERE o.scryfall_id = sc.id
                     AND o.link_method NOT IN ('SAME_SET', 'NAME_ONLY'))
WHERE u.m IN ('SAME_SET', 'NAME_ONLY') AND u.f AND NOT u.n
  AND (SELECT COUNT(*) FROM priced y WHERE y.exp = u.exp AND y.bn = u.bn
       AND y.m IN ('SAME_SET', 'NAME_ONLY')) = 1
GROUP BY u.pid HAVING COUNT(*) = 1;
UPDATE product SET link_method = 'SPECIAL_FOIL', match_type = 'EXACT', finish = NULL,
       finishes = 'foil', scryfall_id = sc.id, oracle_id = sc.oracle_id, name = sc.name,
       set_name = sc.set_name, set_code = sc.set_code, collector_number = sc.collector_number,
       rarity = COALESCE(product.rarity, sc.rarity), released_at = sc.released_at,
       image_normal = sc.image_normal, image_art_crop = sc.image_art_crop,
       link_note = 'Scryfall lists this special foil as its own printing, ' || sc.set_name || ' #'
           || sc.collector_number || ', without a Cardmarket id; this is the only listing of the card '
           || 'that fits it (only ever priced as foil). Prices are for this product.'
FROM starred s JOIN scryfall_card sc ON sc.id = s.sid
WHERE product.id_product = s.pid;
DROP TABLE temp.starred;

-- LotR Holiday Release sells a scroll card's silver foil and its non-foil as two listings
DROP TABLE IF EXISTS temp.priced;
CREATE TEMP TABLE priced AS
SELECT p.id_product AS pid, p.id_expansion AS exp, p.base_name AS bn, p.link_method AS m, p.scryfall_id AS sid,
       MAX(pp.has_nonfoil) AS n, MAX(pp.has_foil) AS f
FROM product p JOIN price_evidence pp ON pp.id_product = p.id_product
JOIN cm_expansion e ON e.id_expansion = p.id_expansion AND e.anchor_set_code IN ('ltr')
WHERE p.hidden = 0 AND p.is_mtg = 1
GROUP BY p.id_product;
DROP TABLE IF EXISTS temp.silver;
CREATE TEMP TABLE silver AS
SELECT u.pid, MIN(x.pid) AS own, MIN(x.sid) AS sid FROM priced u
JOIN priced x ON x.exp = u.exp AND x.bn = u.bn AND x.m = 'CARDMARKET_ID' AND x.n AND NOT x.f
JOIN scryfall_card sc ON sc.id = x.sid AND ',' || sc.finishes || ',' LIKE '%,foil,%'
WHERE u.m IN ('SAME_SET', 'NAME_ONLY') AND u.f AND NOT u.n
  AND (SELECT COUNT(*) FROM priced y WHERE y.exp = u.exp AND y.bn = u.bn
       AND y.m IN ('SAME_SET', 'NAME_ONLY') AND y.f AND NOT y.n) = 1
GROUP BY u.pid HAVING COUNT(*) = 1;
UPDATE product SET link_method = 'SPECIAL_FOIL', match_type = 'EXACT', finish = COALESCE(sc.foil_treatment, 'foil'),
       finishes = 'foil', scryfall_id = sc.id, oracle_id = sc.oracle_id, name = sc.name,
       set_name = sc.set_name, set_code = sc.set_code, collector_number = sc.collector_number,
       rarity = COALESCE(product.rarity, sc.rarity), released_at = sc.released_at,
       image_normal = sc.image_normal, image_art_crop = sc.image_art_crop,
       link_note = 'The ' || foil_label(sc.foil_treatment) || ' of ' || sc.set_name || ' #' || sc.collector_number || ': Cardmarket sells it '
           || 'as its own version (only ever priced as foil) next to the non-foil one. Scryfall has one '
           || 'printing for both. Prices are for this product.'
FROM silver s JOIN scryfall_card sc ON sc.id = s.sid
WHERE product.id_product = s.pid;
UPDATE product SET finish = 'nonfoil' WHERE id_product IN (SELECT own FROM silver);
DROP TABLE temp.silver;
DROP TABLE temp.priced;

-- LotR Holiday Release sells a scroll card's silver foil and its non-foil as two listings
DROP TABLE IF EXISTS temp.priced;
CREATE TEMP TABLE priced AS
SELECT p.id_product AS pid, p.id_expansion AS exp, p.base_name AS bn, p.link_method AS m, p.scryfall_id AS sid,
       MAX(pp.has_nonfoil) AS n, MAX(pp.has_foil) AS f
FROM product p JOIN price_evidence pp ON pp.id_product = p.id_product
JOIN cm_expansion e ON e.id_expansion = p.id_expansion AND e.anchor_set_code IN ('ltr')
WHERE p.hidden = 0 AND p.is_mtg = 1
GROUP BY p.id_product;
DROP TABLE IF EXISTS temp.plain;
CREATE TEMP TABLE plain AS
SELECT u.pid, MIN(x.pid) AS own, MIN(x.sid) AS sid FROM priced u
JOIN priced x ON x.exp = u.exp AND x.bn = u.bn AND x.m = 'CARDMARKET_ID' AND x.f
JOIN scryfall_card sc ON sc.id = x.sid AND sc.foil_treatment = 'silverfoil'
                     AND ',' || sc.finishes || ',' LIKE '%,nonfoil,%'
WHERE u.m IN ('SAME_SET', 'NAME_ONLY') AND u.n
  AND (SELECT COUNT(*) FROM priced y WHERE y.exp = u.exp AND y.bn = u.bn
       AND y.m IN ('SAME_SET', 'NAME_ONLY')) = 1
  AND NOT EXISTS (SELECT 1 FROM product o WHERE o.scryfall_id = x.sid AND o.id_product <> x.pid)
GROUP BY u.pid HAVING COUNT(*) = 1;
UPDATE product SET link_method = 'OTHER_LISTING', match_type = 'EXACT', finish = 'nonfoil',
       finishes = 'nonfoil', scryfall_id = sc.id, oracle_id = sc.oracle_id, name = sc.name,
       set_name = sc.set_name, set_code = sc.set_code, collector_number = sc.collector_number,
       rarity = COALESCE(product.rarity, sc.rarity), released_at = sc.released_at,
       image_normal = sc.image_normal, image_art_crop = sc.image_art_crop,
       link_note = 'The non-foil of ' || sc.set_name || ' #' || sc.collector_number || ': Cardmarket sells '
           || 'it as its own version next to the silver foil one, which Scryfall links. Prices are for this product.'
FROM plain s JOIN scryfall_card sc ON sc.id = s.sid
WHERE product.id_product = s.pid;
UPDATE product SET finish = 'silverfoil' WHERE id_product IN (SELECT own FROM plain);
DROP TABLE temp.plain;
DROP TABLE temp.priced;

-- The List is sold under several expansions
UPDATE product SET link_method = 'OTHER_LISTING', match_type = 'EXACT',
       collector_number = me.collector_number,
       link_note = 'Scryfall''s The List has one ' || me.name || ' (#' || me.collector_number
           || '), and another Cardmarket listing already carries its id. Cardmarket sells The List under '
           || 'more than one expansion (such as Mystery Booster 2 reprints), so this is the same card and art. '
           || 'Prices are for this product.'
FROM scryfall_card me
WHERE product.link_method = 'SAME_SET' AND product.set_code IN ('plst') AND me.id = product.scryfall_id
  AND me.cardmarket_id IS NOT NULL AND me.cardmarket_id <> product.id_product
  AND (me.set_code, me.match_name) IN (SELECT set_code, match_name FROM scryfall_card
                                       WHERE set_code IN ('plst')
                                       GROUP BY set_code, match_name HAVING COUNT(*) = 1);

-- etched foils sold as their own listing, paired in id order with collector number order
DROP TABLE IF EXISTS temp.etched;
CREATE TEMP TABLE etched AS
WITH unmatched AS (
    SELECT id_product, id_expansion, name,
           ROW_NUMBER() OVER (PARTITION BY id_expansion, name ORDER BY id_product) AS k,
           COUNT(*) OVER (PARTITION BY id_expansion, name) AS n
    FROM product WHERE link_method = 'SAME_SET' AND hidden = 0),
etched_printings AS (
    SELECT p.id_expansion, p.name, sc.id AS sid,
           ROW_NUMBER() OVER (PARTITION BY p.id_expansion, p.name
                              ORDER BY CAST(sc.collector_number AS INTEGER), sc.collector_number) AS k,
           COUNT(*) OVER (PARTITION BY p.id_expansion, p.name) AS n
    FROM product p JOIN scryfall_card sc ON sc.id = p.scryfall_id
    WHERE p.link_method = 'CARDMARKET_ID' AND p.hidden = 0 AND sc.set_code IN ('mh2')
      AND (',' || sc.finishes || ',') LIKE '%,etched,%'
      AND NOT EXISTS (SELECT 1 FROM product o WHERE o.scryfall_id = sc.id AND o.finish = 'etched'))
SELECT u.id_product AS pid, e.sid FROM unmatched u
JOIN etched_printings e ON e.id_expansion = u.id_expansion AND e.name = u.name AND e.k = u.k AND e.n = u.n;
UPDATE product SET link_method = 'SPECIAL_FOIL', match_type = 'EXACT', finish = 'etched',
       finishes = 'etched', scryfall_id = sc.id, oracle_id = sc.oracle_id,
       collector_number = sc.collector_number, image_normal = sc.image_normal, image_art_crop = sc.image_art_crop,
       link_note = 'The etched foil of ' || sc.set_name || ' #' || sc.collector_number
           || '. Cardmarket sells it as its own listing; Scryfall has one printing with all three finishes. '
           || '' || 'Prices are for this product.'
FROM etched a JOIN scryfall_card sc ON sc.id = a.sid
WHERE product.id_product = a.pid;
DROP TABLE temp.etched;
DROP TABLE IF EXISTS temp.etched;
CREATE TEMP TABLE etched AS
WITH unmatched AS (
    SELECT id_product, id_expansion, name,
           ROW_NUMBER() OVER (PARTITION BY id_expansion, name ORDER BY id_product) AS k,
           COUNT(*) OVER (PARTITION BY id_expansion, name) AS n
    FROM product WHERE link_method = 'SAME_SET' AND hidden = 0),
etched_printings AS (
    SELECT p.id_expansion, p.name, sc.id AS sid,
           ROW_NUMBER() OVER (PARTITION BY p.id_expansion, p.name
                              ORDER BY CAST(sc.collector_number AS INTEGER), sc.collector_number) AS k,
           COUNT(*) OVER (PARTITION BY p.id_expansion, p.name) AS n
    FROM product p JOIN scryfall_card sc ON sc.id = p.scryfall_id
    WHERE p.link_method = 'CARDMARKET_ID' AND p.hidden = 0 AND sc.set_code IN ('sta')
      AND (',' || sc.finishes || ',') LIKE '%,etched,%'
      AND NOT EXISTS (SELECT 1 FROM product o WHERE o.scryfall_id = sc.id AND o.finish = 'etched'))
SELECT u.id_product AS pid, e.sid FROM unmatched u
JOIN etched_printings e ON e.id_expansion = u.id_expansion AND e.name = u.name AND e.k = u.k AND e.n = u.n;
UPDATE product SET link_method = 'SPECIAL_FOIL', match_type = 'EXACT', finish = 'etched',
       finishes = 'etched', scryfall_id = sc.id, oracle_id = sc.oracle_id,
       collector_number = sc.collector_number, image_normal = sc.image_normal, image_art_crop = sc.image_art_crop,
       link_note = 'The etched foil of ' || sc.set_name || ' #' || sc.collector_number
           || '. Cardmarket sells it as its own listing; Scryfall has one printing with all three finishes. '
           || 'Cardmarket sells Mystical Archive as V.1 English, V.2 Japanese, V.3 English etched and V.4 Japanese etched. ' || 'Prices are for this product.'
FROM etched a JOIN scryfall_card sc ON sc.id = a.sid
WHERE product.id_product = a.pid;
DROP TABLE temp.etched;

-- the seven cards banned in 2020: priced, but shown without art or a Scryfall link
UPDATE product SET link_method = 'WITHDRAWN', match_type = 'NONE', scryfall_id = NULL, image_normal = NULL, image_art_crop = NULL, link_note = 'One of the seven cards Wizards of the Coast banned in 2020 for racist and culturally offensive content. Kept in your collection and priced, but shown without art or a Scryfall link.' WHERE base_name IN ('crusade', 'invoke prejudice', 'jihad', 'cleanse', 'stone-throwing devils', 'pradesh gypsies', 'imprison');
UPDATE product SET hidden = 1
WHERE NOT EXISTS (SELECT 1 FROM collection_item ci WHERE ci.id_product = product.id_product)
  AND NOT EXISTS (SELECT 1 FROM order_line ol WHERE ol.id_product = product.id_product)
  AND (set_name LIKE '%Oversized%'
       OR id_expansion IN (SELECT id_expansion FROM cm_expansion
                           WHERE name LIKE '%Oversized%' OR anchor_set_name LIKE '%Oversized%')
       OR link_method = 'NONE'
       OR kind IN ('TOKEN', 'NON_CARD')
       OR scryfall_id IN (SELECT id FROM scryfall_card WHERE kind = 'TOKEN'));

-- finishes, where it is certain which printing it is
UPDATE product SET finishes = sc.finishes
FROM scryfall_card sc
WHERE sc.id = product.scryfall_id AND product.link_method IN('CARDMARKET_ID', 'MANUAL', 'SAME_NUMBER', 'FREED_PRINTING');
UPDATE product SET finish = 'etched' FROM scryfall_card sc
WHERE sc.id = product.scryfall_id AND product.link_method = 'SAME_NUMBER'
  AND ',' || sc.finishes || ',' LIKE '%,etched,%' AND sc.cardmarket_id IS NOT NULL;

-- finishes: one listing only ever priced as foil, the other only as non-foil
DROP TABLE IF EXISTS temp.split;
CREATE TEMP TABLE split AS
SELECT p.id_product AS pid, p.scryfall_id AS sid,
       MAX(pp.has_nonfoil) AS has_nonfoil, MAX(pp.has_foil) AS has_foil
FROM product p JOIN price_evidence pp ON pp.id_product = p.id_product
WHERE p.hidden = 0 AND p.scryfall_id IN (SELECT scryfall_id FROM product WHERE link_method = 'OTHER_LISTING')
GROUP BY p.id_product;
DELETE FROM split WHERE sid NOT IN (
    SELECT s.sid FROM split s JOIN scryfall_card sc ON sc.id = s.sid
    WHERE ',' || sc.finishes || ',' LIKE '%,nonfoil,%' AND ',' || sc.finishes || ',' LIKE '%,foil,%'
    GROUP BY s.sid
    HAVING COUNT(*) = 2 AND (SELECT COUNT(*) FROM product WHERE scryfall_id = s.sid AND hidden = 0) = 2
       AND SUM(has_nonfoil AND NOT has_foil) = 1 AND SUM(has_foil AND NOT has_nonfoil) = 1);
UPDATE product SET finishes = CASE WHEN s.has_foil THEN 'foil' ELSE 'nonfoil' END,
       finish = CASE WHEN s.has_foil THEN COALESCE(sc.foil_treatment, 'foil') ELSE 'nonfoil' END,
       link_note = COALESCE(link_note || ' ', '') || 'Cardmarket sells the non-foil and the foil of this '
           || 'printing as separate listings; this is the ' || CASE WHEN s.has_foil THEN foil_label(sc.foil_treatment) ELSE 'non-foil' END
           || ' one (the price guide only has ' || CASE WHEN s.has_foil THEN 'foil' ELSE 'non-foil' END
           || ' prices for it).'
FROM split s JOIN scryfall_card sc ON sc.id = s.sid WHERE product.id_product = s.pid;
DROP TABLE temp.split;

-- flags the rest of the app reads
UPDATE product SET foil_only = (finishes IS NOT NULL AND ',' || finishes || ',' NOT LIKE '%,nonfoil,%');
UPDATE product SET (image_back, artist) = (SELECT sc.image_back, sc.artist FROM scryfall_card sc
    WHERE sc.id = product.scryfall_id AND product.image_normal IS NOT NULL);
UPDATE product SET link_certain = link_method IN ('CARDMARKET_ID', 'MANUAL', 'SAME_NUMBER', 'FREED_PRINTING', 'OTHER_LISTING', 'SPECIAL_FOIL', 'TWIN_SET', 'WITHDRAWN'), printing_id = CASE WHEN link_method IN ('CARDMARKET_ID', 'MANUAL', 'SAME_NUMBER', 'FREED_PRINTING', 'OTHER_LISTING', 'SPECIAL_FOIL') THEN scryfall_id END;
UPDATE product SET finish = TRIM(REPLACE(',' || sc.finishes || ',', ',etched,', ','), ',')
FROM scryfall_card sc
WHERE sc.id = product.printing_id AND product.finish IS NULL
  AND TRIM(REPLACE(',' || sc.finishes || ',', ',etched,', ','), ',') IN ('foil', 'nonfoil')
  AND EXISTS (SELECT 1 FROM product e WHERE e.printing_id = product.printing_id AND e.finish = 'etched');
UPDATE product SET foil_treatment = CASE WHEN product.finish = sc.foil_treatment THEN sc.foil_treatment
    WHEN product.finish IS NULL OR product.finish = 'foil' THEN sc.foil_treatment END
FROM scryfall_card sc
WHERE sc.id = product.printing_id AND sc.foil_treatment IS NOT NULL
  AND (product.finish = sc.foil_treatment
       OR NOT EXISTS (SELECT 1 FROM product t WHERE t.printing_id = product.printing_id
                      AND t.finish = sc.foil_treatment));
UPDATE product SET link_note = COALESCE(link_note || ' ', '') || 'Scryfall gives this listing''s Cardmarket id to '
           || s.set_name || ' #' || s.collector_number || ', but a gold-bordered tournament card can''t be that printing.'
FROM stray s WHERE product.id_product = s.id_product;
DROP TABLE temp.stray;
