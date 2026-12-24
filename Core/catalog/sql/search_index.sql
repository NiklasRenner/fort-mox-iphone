-- One narrow row per visible listing with everything search filters on: 5-10 times faster than joining the wide tables.
DELETE FROM card_search;
INSERT INTO card_search (id_product, printing_key, listing_rank, oracle_id, name, set_code, set_name, rarity, released_at,
                         has_image, link_certain, type_line, oracle_text, cmc, colors, color_identity, game_changer,
                         legalities, flavor_name)
SELECT p.id_product, COALESCE(p.printing_id, p.id_product),
       ROW_NUMBER() OVER (PARTITION BY COALESCE(p.printing_id, p.id_product)
                          ORDER BY (p.link_method = 'CARDMARKET_ID') DESC, p.finish IS NOT NULL, p.id_product),
       p.oracle_id, p.name, p.set_code, p.set_name, p.rarity, p.released_at,
       p.image_normal IS NOT NULL, p.link_certain,
       sc.type_line, sc.oracle_text, sc.cmc, sc.colors, sc.color_identity, sc.game_changer, sc.legalities, sc.flavor_name
FROM product p
LEFT JOIN scryfall_card sc ON sc.id = p.scryfall_id
WHERE p.is_mtg = 1 AND p.hidden = 0;
-- the listing that stands for the card in "one per card"
UPDATE card_search SET card_rank = r.rank
FROM (SELECT id_product, ROW_NUMBER() OVER (PARTITION BY COALESCE(oracle_id, name)
             ORDER BY listing_rank = 1 DESC, has_image DESC, released_at DESC, link_certain DESC, id_product) AS rank
      FROM card_search) r
WHERE r.id_product = card_search.id_product;
