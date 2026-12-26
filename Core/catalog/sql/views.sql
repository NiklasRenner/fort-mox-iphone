-- Views over both files, made for each connection when it opens.

-- Every price we know: whole guides of late, what your own file kept of cards that matter to you, and one guide a week before that.
-- The casts matter: without the same type in each part, SQLite reads all prices of every card instead of the ones asked for.
CREATE TEMP VIEW every_price AS
SELECT * FROM price_point
UNION ALL
SELECT * FROM price_history h
WHERE NOT EXISTS (SELECT 1 FROM price_point p WHERE p.id_product = h.id_product AND p.guide_date = h.guide_date)
UNION ALL
SELECT o.id_product, g.guide_date, o.low, o.trend, CAST(NULL AS INTEGER), CAST(NULL AS INTEGER), CAST(NULL AS INTEGER), CAST(NULL AS INTEGER), o.low_foil, o.trend_foil, CAST(NULL AS INTEGER), CAST(NULL AS INTEGER), CAST(NULL AS INTEGER), CAST(NULL AS INTEGER)
FROM past_guide g CROSS JOIN past_price o ON o.guide = g.guide
WHERE NOT EXISTS (SELECT 1 FROM price_point p WHERE p.id_product = o.id_product AND p.guide_date = g.guide_date)
  AND NOT EXISTS (SELECT 1 FROM price_history h WHERE h.id_product = o.id_product AND h.guide_date = g.guide_date);

-- What a listing's prices mean. A foil-only printing has no non-foil price, and a copy is worth the higher of trend and
-- lowest offer (the trend lags behind when a price jumps), unless that offer is a lone one over ten times the trend.
CREATE TEMP VIEW product_price AS
SELECT pp.id_product, pp.guide_date,
       CASE WHEN p.foil_only = 1 THEN NULL ELSE pp.low END   AS low,
       CASE WHEN p.foil_only = 1 THEN NULL ELSE pp.trend END AS trend,
       CASE WHEN p.foil_only = 1 THEN NULL ELSE pp.avg END   AS avg,
       CASE WHEN p.foil_only = 1 THEN NULL ELSE pp.avg1 END  AS avg1,
       CASE WHEN p.foil_only = 1 THEN NULL ELSE pp.avg7 END  AS avg7,
       CASE WHEN p.foil_only = 1 THEN NULL ELSE pp.avg30 END AS avg30,
       pp.low_foil, pp.trend_foil, pp.avg_foil, pp.avg1_foil, pp.avg7_foil, pp.avg30_foil,
       CASE WHEN p.foil_only = 1 THEN NULL
            WHEN pp.low > 10 * pp.trend THEN pp.trend
            ELSE MAX(pp.trend, COALESCE(pp.low, pp.trend)) END                 AS value,
       CASE WHEN pp.low_foil > 10 * pp.trend_foil THEN pp.trend_foil
            ELSE MAX(pp.trend_foil, COALESCE(pp.low_foil, pp.trend_foil)) END  AS value_foil
FROM every_price pp JOIN product p ON p.id_product = pp.id_product;
