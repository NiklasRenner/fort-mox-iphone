#include "catalog.h"

#include "card_row.h"
#include "names.h"

#include <algorithm>
#include <cstring>
#include <fstream>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
#include <unordered_map>

namespace {

uint64_t hash(std::string_view text, uint64_t from = 0xcbf29ce484222325) {
    for (unsigned char c : text) from = (from ^ c) * 0x100000001b3;
    return from;
}

uint64_t hash(const std::vector<Value>& row, size_t columns) {
    uint64_t out = 0xcbf29ce484222325;
    for (size_t i = 0; i < columns; i++) {
        out = hash(std::string_view("\0123456" + row[i].index(), 1), out);
        if (auto* text = std::get_if<std::string>(&row[i])) out = hash(*text, out);
        else if (auto* whole = std::get_if<int64_t>(&row[i])) out = hash(std::to_string(*whole), out);
        else if (auto* number = std::get_if<double>(&row[i])) out = hash(std::to_string(*number), out);
    }
    return out;
}

/// A tag's name in one spelling: "Mana_Rock " -> "mana-rock".
std::string tagName(std::string_view name) {
    std::string out;
    for (char c : names::lower(name))
        if (c != ' ' && c != '\t' && c != '_') out += c;
        else if (!out.empty() && out.back() != '-') out += '-';
    while (!out.empty() && out.back() == '-') out.pop_back();
    return out;
}

/// Cardmarket writes 0 where it has no price.
std::optional<int64_t> cents(const Json& product, const char* field) {
    double euros;
    if (product[field].get(euros) != simdjson::SUCCESS) return {};
    auto out = (int64_t)std::floor(euros * 100 + .5);
    return out ? std::optional(out) : std::nullopt;
}

std::optional<int64_t> whole(const Json& from, const char* field) {
    int64_t value;
    return from[field].get(value) == simdjson::SUCCESS ? std::optional(value) : std::nullopt;
}

std::optional<std::string_view> text(const Json& from, const char* field) {
    std::string_view value;
    return from[field].get(value) == simdjson::SUCCESS ? std::optional(value) : std::nullopt;
}

}  // namespace

Catalog::Catalog(const std::string& catalogFile, const std::string& mineFile, const std::string& sqlFolder) : db(catalogFile), sqlFolder(sqlFolder) {
    {
        Database mine(mineFile);
        mine.transaction([&] { mine.run(script("mine.sql")); });
    }
    db.run("PRAGMA synchronous = NORMAL");
    db.attach(mineFile, "mine");
    names::addTo(db);
    db.transaction([&] { db.run(script("catalog.sql")); });
    db.run(script("views.sql"));
}

std::string Catalog::script(const std::string& name) const {
    std::ifstream in(sqlFolder + "/" + name);
    std::stringstream out;
    out << in.rdbuf();
    if (out.str().empty()) throw std::runtime_error("missing from the app: " + name);
    return out.str();
}

std::string Catalog::about(const std::string& key) { return db.value("SELECT value FROM app_state WHERE key = ?", key); }

void Catalog::remember(const std::string& key, const std::string& value) { db.change("INSERT OR REPLACE INTO app_state (key, value) VALUES (?, ?)", key, value); }

void Catalog::update(const Files& files, const std::function<void(const std::string&)>& step) {
    auto say = [&](const char* what) { if (step) step(what); };
    db.transaction([&] {
        if (!files.cards.empty()) say("Reading Scryfall's cards"), importCards(files.cards), remember("cards.made", files.cardsMade);
        if (!files.products.empty()) say("Reading Cardmarket's products"), importProducts(files.products);
        if (!files.prices.empty()) say("Reading today's prices"), importPrices(files.prices);
        if (!files.tags.empty()) say("Reading what cards do"), importTags(files.tags), remember("tags.made", files.tagsMade);
        say("Matching cards and prices");
        link();
        say("Preparing search");
        refreshSearch();
        refreshPrices();
    });
    keepPriceHistory();
    db.prepare("PRAGMA wal_checkpoint(TRUNCATE)").run();
}

/// Only cards that changed are written: most days that is a handful out of 120,000.
void Catalog::importCards(const std::string& file) {
    std::unordered_map<std::string, int64_t> before;
    for (auto known = db.prepare("SELECT id, row_hash FROM scryfall_card"); known.step();) before[known.text(0)] = known.integer(1);

    std::string marks = "?";
    size_t columns = std::count(CARD_COLUMNS, CARD_COLUMNS + strlen(CARD_COLUMNS), ',') + 1;
    for (size_t i = 0; i < columns; i++) marks += ",?";
    auto write = db.prepare(std::string("INSERT OR REPLACE INTO scryfall_card (") + CARD_COLUMNS + ", row_hash) VALUES (" + marks + ")");
    uint64_t deciding = 0;
    size_t count = 0;
    readLines(file, [&](const Json& card) {
        auto row = cardRow(card);
        deciding += hash(row, LINK_COLUMNS);  // a sum: the order of the file doesn't matter
        auto now = (int64_t)hash(row, row.size());
        count++;
        auto old = before.find(std::get<std::string>(row[0]));
        bool same = old != before.end() && old->second == now;
        if (old != before.end()) before.erase(old);
        if (same) return;
        int at = 0;
        for (auto& value : row) std::visit([&](auto& v) { write.bind(++at, v); }, value);
        write.bind(++at, now);
        write.step();
        write.reset();
    });
    if (count < 50'000) throw std::runtime_error("Scryfall's file holds only " + std::to_string(count) + " cards");
    for (auto& [id, unused] : before) db.change("DELETE FROM scryfall_card WHERE id = ?", id);
    remember("cards.count", std::to_string(count));
    remember("cards.deciding", std::to_string(deciding));
}

void Catalog::importProducts(const std::string& file) {
    auto write = db.prepare("INSERT INTO cm_product (id_product, name, id_expansion, id_metacard, date_added) VALUES (?,?,?,?,?) "
                            "ON CONFLICT(id_product) DO UPDATE SET name = excluded.name, id_expansion = excluded.id_expansion, "
                            "id_metacard = excluded.id_metacard, date_added = excluded.date_added");
    readList(file, "products", [](auto&) { return true; }, [&](const Json& p) {
        write.run(whole(p, "idProduct"), text(p, "name"), whole(p, "idExpansion"), whole(p, "idMetacard"), text(p, "dateAdded"));
    });
}

/// One guide a day counts, the first one read.
void Catalog::importPrices(const std::string& file) {
    std::string date, createdAt;
    int64_t count = 0;
    auto point = db.prepare("INSERT OR IGNORE INTO price_point (id_product, guide_date, low, trend, avg, avg1, avg7, avg30, "
                            "low_foil, trend_foil, avg_foil, avg1_foil, avg7_foil, avg30_foil) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)");
    auto evidence = db.prepare("INSERT INTO price_evidence (id_product, has_nonfoil, has_foil) VALUES (?,?,?) "
                               "ON CONFLICT(id_product) DO UPDATE SET has_nonfoil = excluded.has_nonfoil OR has_nonfoil, "
                               "has_foil = excluded.has_foil OR has_foil WHERE excluded.has_nonfoil > has_nonfoil OR excluded.has_foil > has_foil");
    readList(file, "priceGuides", [&](const std::string& made) {
        createdAt = made;
        date = made.substr(0, 10);
        return db.value("SELECT 1 FROM price_snapshot WHERE guide_date = ?", date).empty();
    }, [&](const Json& p) {
        auto id = whole(p, "idProduct");
        auto trend = cents(p, "trend"), trendFoil = cents(p, "trend-foil");
        point.run(id, date, cents(p, "low"), trend, cents(p, "avg"), cents(p, "avg1"), cents(p, "avg7"), cents(p, "avg30"), cents(p, "low-foil"),
                  trendFoil, cents(p, "avg-foil"), cents(p, "avg1-foil"), cents(p, "avg7-foil"), cents(p, "avg30-foil"));
        evidence.run(id, trend.has_value(), trendFoil.has_value());
        count++;
    });
    if (count) db.change("INSERT INTO price_snapshot (guide_date, created_at, source_file_id, product_count) VALUES (?,?,0,?)", date, createdAt, count);
}

/// A label holds the cards of its Scryfall tags and of every tag below those, as Scryfall's own search has it.
void Catalog::importTags(const std::string& file) {
    struct Tag {
        std::vector<std::string> cards, below;
    };
    std::unordered_map<std::string, Tag> tags;
    std::unordered_map<std::string, std::string> bySlug, byOtherName;
    readLines(file, [&](const Json& t) {
        if (text(t, "type") != "oracle") return;
        std::string id(text(t, "id").value_or(""));
        auto& tag = tags[id];
        simdjson::dom::array list;
        bySlug[tagName(text(t, "slug").value_or(""))] = id;
        byOtherName.emplace(tagName(text(t, "label").value_or("")), id);
        if (t["aliases"].get(list) == simdjson::SUCCESS)
            for (std::string_view name : list) byOtherName.emplace(tagName(name), id);
        if (t["taggings"].get(list) == simdjson::SUCCESS)
            for (auto card : list)
                if (auto oracle = text(card, "oracle_id")) tag.cards.emplace_back(*oracle);
        if (t["child_ids"].get(list) == simdjson::SUCCESS)
            for (std::string_view child : list) tag.below.emplace_back(child);
    });
    if (tags.empty()) throw std::runtime_error("Scryfall's tag file is empty");

    db.change("DELETE FROM card_tag");
    auto write = db.prepare("INSERT OR IGNORE INTO card_tag (tag, oracle_id) VALUES (?, ?)");
    std::istringstream labels(script("card-tags.txt"));
    std::string order;
    for (std::string line; std::getline(labels, line);) {
        line = line.substr(0, line.find('#'));
        std::istringstream words(line);
        std::string label, equals;
        if (!(words >> label >> equals)) continue;
        order += (order.empty() ? "" : ",") + label;
        std::set<std::string> seen;
        std::vector<std::string> open;
        for (std::string name; words >> name;) {
            auto slug = bySlug.find(tagName(name));
            auto found = slug != bySlug.end() ? slug : byOtherName.find(tagName(name));
            if (found != byOtherName.end() && found != bySlug.end()) open.push_back(found->second);
        }
        while (!open.empty()) {
            auto id = open.back();
            open.pop_back();
            auto tag = tags.find(id);
            if (tag == tags.end() || !seen.insert(id).second) continue;
            for (auto& card : tag->second.cards) write.run(label, card);
            open.insert(open.end(), tag->second.below.begin(), tag->second.below.end());
        }
    }
    remember("tags.labels", order);
}

/// Links are worked out again only when something they depend on changed: new cards or listings, a listing's first (foil)
/// price, a listing in an order or your collection for the first time, a printing you picked, or the rules.
void Catalog::link() {
    auto rules = script("links.sql");
    auto stamp = std::to_string(hash(rules)) + "|" + about("cards.deciding") + "|" + db.value(
        "SELECT (SELECT COUNT(*) || '/' || COALESCE(SUM(id_product * 31 + id_expansion), 0) || '/' || SUM(LENGTH(name)) FROM cm_product)"
        " || '|' || (SELECT COUNT(*) || '/' || COALESCE(SUM(has_nonfoil), 0) || '/' || COALESCE(SUM(has_foil), 0) FROM price_evidence)"
        " || '|' || (SELECT COUNT(*) || '/' || COALESCE(MAX(id), 0) FROM order_line)"
        " || '|' || (SELECT COUNT(*) || '/' || COALESCE(SUM(id_product), 0) FROM (SELECT DISTINCT id_product FROM collection_item))"
        " || '|' || (SELECT COALESCE(GROUP_CONCAT(id_product || ':' || scryfall_id, ';'), '')"
        "            FROM (SELECT id_product, scryfall_id FROM link_override ORDER BY id_product))");
    if (about("links") == stamp) return;
    db.run(rules);
    remember("links", stamp);
}

void Catalog::refreshSearch() {
    auto script = this->script("search_index.sql");
    // the cards' own words change without changing a link: the sum of all row hashes shows it
    auto stamp = std::to_string(hash(script)) + "|" + about("links") + "|" + db.value("SELECT COUNT(*) || '/' || TOTAL(row_hash) FROM scryfall_card");
    if (about("search") == stamp) return;
    db.run(script);
    remember("search", stamp);
}

void Catalog::refreshPrices() {
    auto latest = db.value("SELECT MAX(guide_date) FROM price_snapshot");
    if (latest.empty()) return;
    // whole guides: every day of the last week (for "this week's movers"), one a week for a month (for "since last month")
    db.change("DELETE FROM price_snapshot WHERE guide_date < DATE(?1, '-8 days') AND guide_date NOT IN "
              "(SELECT MIN(guide_date) FROM price_snapshot WHERE guide_date >= DATE(?1, '-38 days') GROUP BY CAST(JULIANDAY(guide_date) / 7 AS INTEGER))", latest);
    db.change("DELETE FROM price_point WHERE guide_date NOT IN (SELECT guide_date FROM price_snapshot)");

    // your own cards know a month back from your file, also when this phone hasn't fetched prices for a month yet
    auto previous = db.value("SELECT MAX(guide_date) FROM (SELECT guide_date FROM price_snapshot UNION SELECT guide_date FROM price_history) "
                             "WHERE guide_date <= DATE(?, '-30 days')", latest);
    if (previous.empty()) previous = db.value("SELECT MIN(guide_date) FROM price_snapshot");
    auto script = this->script("current_prices.sql");
    auto stamp = std::to_string(hash(script)) + "|" + latest + "|" + previous + "|" + about("search");
    if (about("prices") == stamp) return;
    auto fill = [&](std::string sql) {
        for (auto& [name, date] : {std::pair(":latest", latest), std::pair(":previous", previous)})
            for (size_t at; (at = sql.find(name)) != sql.npos;) sql.replace(at, strlen(name), "'" + date + "'");
        return sql;
    };
    db.run(fill(script));
    remember("prices", stamp);
    remember("prices.latest", latest);
    remember("prices.previous", previous);
}

/// Copies the prices of cards that matter to you to your own file, which keeps them for good. Its own transaction, as it
/// changes the other file; when it is missed, the next update does it.
void Catalog::keepPriceHistory() {
    db.change("INSERT OR IGNORE INTO price_history SELECT * FROM price_point WHERE id_product IN ("
              "SELECT id_product FROM copy UNION SELECT id_product FROM order_line UNION SELECT id_product FROM list_card "
              "UNION SELECT p.id_product FROM deck_card d JOIN product p ON p.scryfall_id = d.scryfall_id)");
}

size_t Catalog::writeCardList(const std::string& file) {
    std::ofstream out(file, std::ios::trunc);
    auto cards = db.prepare(
        "SELECT id, oracle_id, name, flavor_name, set_code, collector_number, illustration_id, CASE WHEN image_back IS NOT NULL THEN illustration_back_id END,"
        " image_normal, image_back, digital = 0 AND image_normal IS NOT NULL"
        " AND layout NOT IN ('token', 'double_faced_token', 'emblem', 'art_series', 'vanguard')"
        " FROM scryfall_card ORDER BY released_at DESC, set_code, collector_number");
    size_t count = 0;
    for (; cards.step(); count++)
        for (int i = 0; i < 11; i++) {
            auto field = cards.text(i);
            std::replace_if(field.begin(), field.end(), [](char c) { return c == '\t' || c == '\n'; }, ' ');
            out << field << (i < 10 ? '\t' : '\n');
        }
    out.close();
    if (!out) throw std::runtime_error("can't write the card list");
    return count;
}
