#!/usr/bin/env python3
"""Makes the first backup for the phone out of the desktop app's database, which is only read.

    python3 starter.py <copy of vault.db> <Fort Mox.fortmox>

The phone restores the file as any other backup. It holds the collection, orders without their sellers, decks, printings you
picked yourself, and the prices so far of all cards in those. Scans that still wait on the PC stay there.
"""
import os
import sqlite3
import sys
from pathlib import Path

TABLES = ("purchase_order", "order_line", "deck", "deck_card", "link_override")


def columns(db, schema, table):
    return [row[0] for row in db.execute("SELECT name FROM pragma_table_info(?, ?)", (table, schema))]


def make(vault, file):
    if os.path.exists(file):
        os.remove(file)
    db = sqlite3.connect(file, uri=True)
    db.executescript((Path(__file__).parent.parent / "Core/catalog/sql/mine.sql").read_text())
    db.execute("ATTACH ? AS pc", (f"{Path(vault).resolve().as_uri()}?mode=ro&immutable=1",))
    if db.execute("PRAGMA pc.quick_check").fetchone()[0] != "ok":
        sys.exit("The desktop app's database is damaged or was still being written.")

    db.execute("""INSERT INTO source_file (id, fingerprint, file_name, kind, size_bytes, imported_at, summary)
                  SELECT id, sha256, file_name, kind, size_bytes, imported_at, summary FROM pc.source_file
                  WHERE id IN (SELECT source_file_id FROM pc.purchase_order)""")
    for table in TABLES:
        both = ", ".join(c for c in columns(db, "main", table) if c in columns(db, "pc", table))
        db.execute(f"INSERT INTO main.{table} ({both}) SELECT {both} FROM pc.{table}")
    db.execute("""WITH RECURSIVE one(id, nr) AS (SELECT id, 1 FROM pc.collection_item
                    UNION ALL SELECT one.id, nr + 1 FROM one JOIN pc.collection_item c ON c.id = one.id WHERE nr < c.quantity)
                  INSERT INTO copy (id_product, foil, condition, language, unit_price_cents, acquired_on, source_order_line, note, added_at)
                  SELECT id_product, foil, condition, language, unit_price_cents, acquired_on, source_order_line, note, added_at
                  FROM one JOIN pc.collection_item c ON c.id = one.id ORDER BY c.id, nr""")
    prices = ", ".join(columns(db, "main", "price_history"))
    db.execute(f"""INSERT INTO price_history ({prices}) SELECT {prices} FROM pc.price_point
                   WHERE id_product IN (SELECT id_product FROM copy UNION SELECT id_product FROM main.order_line
                                        UNION SELECT p.id_product FROM pc.product p JOIN main.deck_card d ON d.scryfall_id = p.scryfall_id)""")

    lost = db.execute("PRAGMA main.foreign_key_check").fetchall()
    cards = db.execute("SELECT (SELECT COUNT(*) FROM copy), (SELECT SUM(quantity) FROM pc.collection_item)").fetchone()
    if lost or cards[0] != cards[1]:
        sys.exit(f"Not everything came along: {cards}, {lost[:3]}")
    db.commit()
    db.execute("DETACH pc")
    db.execute("VACUUM")
    for table in ("copy", "purchase_order", "order_line", "deck", "deck_card", "link_override", "price_history"):
        print(f"{table}: {db.execute(f'SELECT COUNT(*) FROM {table}').fetchone()[0]}")
    db.close()


if __name__ == "__main__":
    make(*sys.argv[1:])
