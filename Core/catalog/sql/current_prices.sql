-- Prices and values on the newest price guide (:latest) and on the one about 30 days before it (:previous).
DELETE FROM current_price;
INSERT INTO current_price (id_product, trend, trend_foil, low, low_foil, avg7, avg7_foil, trend_prev, trend_foil_prev,
                           value, value_foil, value_prev, value_foil_prev, price)
SELECT *, COALESCE(value, value_foil)
FROM (SELECT id_product,
             MAX(CASE WHEN guide_date = :latest   THEN trend END)      AS trend,
             MAX(CASE WHEN guide_date = :latest   THEN trend_foil END) AS trend_foil,
             MAX(CASE WHEN guide_date = :latest   THEN low END)        AS low,
             MAX(CASE WHEN guide_date = :latest   THEN low_foil END)   AS low_foil,
             MAX(CASE WHEN guide_date = :latest   THEN avg7 END)       AS avg7,
             MAX(CASE WHEN guide_date = :latest   THEN avg7_foil END)  AS avg7_foil,
             MAX(CASE WHEN guide_date = :previous THEN trend END)      AS trend_prev,
             MAX(CASE WHEN guide_date = :previous THEN trend_foil END) AS trend_foil_prev,
             MAX(CASE WHEN guide_date = :latest   THEN value END)      AS value,
             MAX(CASE WHEN guide_date = :latest   THEN value_foil END) AS value_foil,
             MAX(CASE WHEN guide_date = :previous THEN value END)      AS value_prev,
             MAX(CASE WHEN guide_date = :previous THEN value_foil END) AS value_foil_prev
      FROM product_price
      WHERE guide_date IN (:latest, :previous)
      GROUP BY id_product);
-- For "cheapest first": the price beside what search filters on, and each card's cheapest printing (price_rank 1).
UPDATE card_search SET price_rank = NULL, price = (SELECT cp.price FROM current_price cp WHERE cp.id_product = card_search.id_product);
UPDATE card_search SET price_rank = 1
WHERE id_product IN (
    SELECT id_product FROM (
        SELECT id_product, ROW_NUMBER() OVER (PARTITION BY COALESCE(oracle_id, name)
                                              ORDER BY price, released_at DESC, link_certain DESC, id_product) AS card_rn
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY printing_key ORDER BY price, listing_rank) AS printing_rn
              FROM card_search WHERE price IS NOT NULL)
        WHERE printing_rn = 1)
    WHERE card_rn = 1);
