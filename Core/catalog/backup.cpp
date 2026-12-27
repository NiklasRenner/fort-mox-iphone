#include "backup.h"

#include <algorithm>
#include <cstdio>
#include <stdexcept>
#include <vector>

namespace backup {
namespace {

/// Every table of yours, those that others point to first. done_change and cloud stay out: they are about this phone, not your cards.
const char* const TABLES[] = {"source_file", "purchase_order", "order_line", "collection", "copy", "copy_place", "copy_order", "card_list", "list_card", "deck", "deck_uid", "deck_card", "link_override", "price_history", "scan_session", "scan", "scan_guess", "session_place"};
/// Without these it isn't a copy of a collection.
const char* const NEEDED[] = {"copy", "deck", "deck_card", "purchase_order", "order_line"};

std::string quoted(const std::string& text) {
    std::string out = "'";
    for (char c : text) out += c == '\'' ? "''" : std::string(1, c);
    return out + "'";
}

std::vector<std::string> columns(Database& db, const std::string& schema, const std::string& table) {
    std::vector<std::string> out;
    for (auto info = db.prepare("SELECT name FROM pragma_table_info(" + quoted(table) + ", " + quoted(schema) + ")"); info.step();) out.push_back(info.text(0));
    return out;
}

/// The copy, opened next to `db` under the name "old" for as long as this lives.
class Opened {
public:
    Opened(Database& db, const std::string& file) : db(db) {
        try {
            db.run("ATTACH " + quoted(file) + " AS old");
            for (auto table : NEEDED)
                if (columns(db, "old", table).empty()) throw std::runtime_error("no " + std::string(table));
        } catch (const std::exception&) {
            close();
            throw std::runtime_error("This file isn't a Fort Mox backup.");
        }
        if (db.value("PRAGMA old.quick_check") != "ok") {
            close();
            throw std::runtime_error("This backup is damaged.");
        }
    }
    ~Opened() { close(); }

private:
    void close() {
        db.forget();
        sqlite3_exec(db.raw(), "DETACH old", nullptr, nullptr, nullptr);
    }
    Database& db;
};

}  // namespace

void save(Database& mine, const std::string& file) {
    std::remove(file.c_str());
    mine.run("VACUUM main INTO " + quoted(file));
    Database copy(file);
    copy.run("DELETE FROM done_change; DELETE FROM cloud; PRAGMA journal_mode = DELETE;");
}

Contents look(const std::string& file) {
    Database db(":memory:");
    Opened old(db, file);
    auto count = [&](const char* sql) { return (int64_t)std::stoll(db.value(sql)); };
    return {count("SELECT COUNT(*) FROM old.copy WHERE gone_at IS NULL"), count("SELECT COUNT(*) FROM old.deck"), count("SELECT COUNT(*) FROM old.purchase_order")};
}

void restore(Database& mine, const std::string& file) {
    Opened old(mine, file);
    mine.transaction([&] {
        mine.run("PRAGMA defer_foreign_keys = ON");
        for (size_t i = std::size(TABLES); i-- > 0;) mine.run("DELETE FROM main." + std::string(TABLES[i]));
        for (std::string table : TABLES) {
            auto theirs = columns(mine, "old", table);
            std::string both;
            for (auto& column : columns(mine, "main", table))
                if (std::find(theirs.begin(), theirs.end(), column) != theirs.end()) both += (both.empty() ? "" : ",") + column;
            // replace: a deck has got a uid by itself already
            if (!both.empty()) mine.run("INSERT OR REPLACE INTO main." + table + " (" + both + ") SELECT " + both + " FROM old." + table);
        }
        mine.run("DELETE FROM cloud WHERE key IN ('base', 'sent')");
        // a copy from before there were collections (as mine.sql does for a phone from then)
        mine.run("INSERT INTO collection (name, created_at) SELECT 'My collection', strftime('%Y-%m-%dT%H:%M:%SZ') WHERE NOT EXISTS (SELECT 1 FROM collection)");
    });
}

}  // namespace backup
