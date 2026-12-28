#include "card_row.h"

#include "names.h"

#include <optional>

const char* const CARD_COLUMNS =
    "id, oracle_id, cardmarket_id, name, set_code, set_name, collector_number, rarity, released_at, mana_cost, type_line, "
    "oracle_text, flavor_text, artist, image_normal, image_large, image_art_crop, image_back, finishes, frame_effects, promo, "
    "full_art, scryfall_uri, cardmarket_uri, layout, digital, border_color, promo_types, card_back_id, match_name, kind, "
    "foil_treatment, cmc, colors, game_changer, legalities, color_identity, flavor_name, stats, image_jpeg, image_back_jpeg, "
    "illustration_id, illustration_back_id";
const char* const FACE_COLUMNS = "card_id, place, name, flavor_name, mana_cost, type_line, stats, oracle_text, flavor_text";

namespace {

using Text = std::optional<std::string>;
using Faces = std::vector<Json>;

/// The formats that search and the deck check know.
constexpr const char* FORMATS[] = {"standard", "pioneer", "modern", "legacy", "vintage", "commander", "duel", "pauper"};

/// Scryfall's names for a picture, best first. The last ones are gone after 1 January 2027.
using Sizes = std::initializer_list<const char*>;
constexpr Sizes CARD = {"grid", "jpeg", "normal"}, LARGE = {"display", "large"}, ART = {"art", "art_crop"}, JPEG = {"jpeg", "normal"};

bool given(const Json& from, const char* field) { return from[field].error() == simdjson::SUCCESS; }

Text text(const Json& from, const char* field) {
    std::string_view value;
    return from[field].get(value) == simdjson::SUCCESS ? Text(value) : std::nullopt;
}

bool flag(const Json& from, const char* field) {
    bool value;
    return from[field].get(value) == simdjson::SUCCESS && value;
}

template <class Each> bool eachText(const Json& from, const char* field, Each each) {
    simdjson::dom::array values;
    if (from[field].get(values) != simdjson::SUCCESS) return false;
    for (std::string_view value : values) each(value);
    return true;
}

Text joined(const Json& from, const char* field) {
    Text out;
    eachText(from, field, [&](std::string_view value) { out = out ? *out + "," + std::string(value) : std::string(value); });
    return out;
}

/// The face says it when the card itself doesn't.
Text either(const Json& card, const Json& front, const char* field) { return text(given(card, field) ? card : front, field); }

std::string inOrder(const std::string& found) {
    std::string out;
    for (char c : std::string_view("WUBRG"))
        if (found.find(c) != found.npos) out += c;
    return out;
}

/// Both faces of a double-faced card together; "" is colourless.
Text colors(const Json& card, const Faces& faces) {
    std::string found;
    auto add = [&](std::string_view color) { found += color; };
    bool known = eachText(card, "colors", add);
    if (!given(card, "colors"))
        for (auto& face : faces) known |= eachText(face, "colors", add);
    return known ? Text(inOrder(found)) : std::nullopt;
}

Text identity(const Json& card) {
    std::string found;
    return eachText(card, "color_identity", [&](std::string_view color) { found += color; }) ? Text(inOrder(found)) : std::nullopt;
}

/// The name printed on a crossover card instead of its own.
Text flavorName(const Json& card, const Faces& faces) {
    if (auto own = text(card, "flavor_name")) return own;
    Text out;
    for (auto& face : faces)
        if (auto name = text(face, "flavor_name")) out = out ? *out + " // " + *name : *name;
    return out;
}

/// Power and toughness, loyalty or defense.
Text stats(const Json& face) {
    if (auto power = text(face, "power")) return *power + "/" + text(face, "toughness").value_or("null");
    if (auto loyalty = text(face, "loyalty")) return loyalty;
    return text(face, "defense");
}

Text stats(const Json& card, const Faces& faces) {
    std::string out;
    bool any = false;
    for (size_t i = 0; i < faces.size(); i++) {
        auto one = stats(faces[i]);
        any |= one && !one->empty();
        out += (i ? " // " : "") + one.value_or("");
    }
    return any ? Text(out) : stats(card);
}

/// Scryfall calls a few digital-only and acorn cards legal in Duel Commander; legal in neither Vintage nor Commander, they aren't.
Text legalities(const Json& card) {
    Json all;
    if (card["legalities"].get(all) != simdjson::SUCCESS || !all.is_object()) return {};
    std::string out;
    for (std::string format : FORMATS) {
        auto standing = text(all, format.c_str());
        if (!standing) continue;
        if (format == "duel" && standing == "legal" && text(all, "vintage") == "not_legal" && text(all, "commander") == "not_legal") standing = "not_legal";
        out += (out.empty() ? "\"" : ",\"") + format + "\":\"" + *standing + "\"";
    }
    return "{" + out + "}";
}

Faces facesOf(const Json& card) {
    Faces out;
    simdjson::dom::array listed;
    if (card["card_faces"].get(listed) == simdjson::SUCCESS)
        for (auto face : listed) out.push_back(face);
    return out;
}

/// The same card printed on both sides: only its faces have a type, rules and a mana value.
bool sameOnBoth(const Json& card, const Faces& faces) {
    return faces.size() > 1 && text(card, "layout") == "reversible_card" && text(faces[0], "oracle_id") == text(faces[1], "oracle_id");
}

Text rules(const Json& card, const Faces& faces, bool sameOnBothSides) {
    auto own = text(card, "oracle_text");
    if (!own && sameOnBothSides) own = text(faces[0], "oracle_text");
    if (own || faces.empty()) return own;
    std::string out;
    for (auto& face : faces) out += (out.empty() ? "" : "\n—\n") + text(face, "name").value_or("") + ": " + text(face, "oracle_text").value_or("");
    return out;
}

Text type(const Json& card, const Faces& faces, bool sameOnBothSides) {
    auto own = text(card, "type_line");
    if (own || faces.empty()) return own;
    if (sameOnBothSides) return text(faces[0], "type_line");
    std::string out;
    bool any = false;
    for (size_t i = 0; i < faces.size(); i++) {
        auto one = text(faces[i], "type_line");
        any |= one.has_value();
        out += (i ? " // " : "") + one.value_or("");
    }
    return any ? Text(out) : std::nullopt;
}

Text picture(const std::optional<Json>& from, Sizes sizes) {
    Json addresses;
    if (!from || (*from)["image_uris"].get(addresses) != simdjson::SUCCESS) return {};
    for (auto* size : sizes)
        if (auto address = text(addresses, size)) return address;
    return {};
}

Value value(const Text& text) { return text ? Value(*text) : Value(nullptr); }
Value value(bool flag) { return int64_t(flag); }

}  // namespace

std::vector<Value> cardRow(const Json& card) {
    const Faces faces = facesOf(card);
    const Json& front = faces.empty() ? card : faces[0];
    std::optional<Json> back = faces.size() > 1 ? std::optional(faces[1]) : std::nullopt;
    Json ignored;
    bool backHasPicture = back && (*back)["image_uris"].get(ignored) == simdjson::SUCCESS;
    const Json& pictured = given(card, "image_uris") ? card : front;
    bool sameOnBothSides = sameOnBoth(card, faces);

    Value cardmarket = nullptr, manaValue = nullptr;
    int64_t id;
    double number;
    if (card["cardmarket_id"].get(id) == simdjson::SUCCESS) cardmarket = id;
    if ((given(card, "cmc") ? card : front)["cmc"].get(number) == simdjson::SUCCESS) manaValue = number;
    Json shops;
    auto cardmarketPage = card["purchase_uris"].get(shops) == simdjson::SUCCESS ? text(shops, "cardmarket") : std::nullopt;
    auto name = text(card, "name"), typeLine = type(card, faces, sameOnBothSides), layout = text(card, "layout"), promoTypes = joined(card, "promo_types");

    return {
        value(text(card, "id")), value(either(card, front, "oracle_id")), cardmarket, value(name), value(text(card, "set")),
        value(text(card, "set_name")), value(text(card, "collector_number")), value(text(card, "rarity")), value(text(card, "released_at")),
        value(either(card, front, "mana_cost")), value(typeLine), value(rules(card, faces, sameOnBothSides)), value(either(card, front, "flavor_text")),
        value(either(card, front, "artist")), value(picture(pictured, CARD)), value(picture(pictured, LARGE)), value(picture(pictured, ART)),
        value(picture(back, CARD)), value(joined(card, "finishes")), value(joined(card, "frame_effects")), value(flag(card, "promo")),
        value(flag(card, "full_art")), value(text(card, "scryfall_uri")), value(cardmarketPage), value(layout), value(flag(card, "digital")),
        value(text(card, "border_color")), value(promoTypes), value(text(card, "card_back_id")), names::cardName(name.value_or("")),
        std::string(names::cardKind(typeLine.value_or(""), layout.value_or(""))), value(names::specialFoil(promoTypes.value_or(""))),
        // from here on nothing decides a link
        manaValue, value(colors(card, faces)), value(flag(card, "game_changer")), value(legalities(card)), value(identity(card)),
        value(flavorName(card, faces)), value(sameOnBothSides ? stats(front) : stats(card, faces)), value(picture(pictured, JPEG)),
        value(picture(back, JPEG)), value(either(card, front, "illustration_id")),
        value(backHasPicture ? text(*back, "illustration_id") : std::nullopt),
    };
}

std::vector<std::vector<Value>> faceRows(const Json& card) {
    std::vector<std::vector<Value>> out;
    const Faces faces = facesOf(card);
    // an art card has a picture and a signature, and says nothing
    if (faces.size() < 2 || sameOnBoth(card, faces) || text(card, "layout") == "art_series") return out;
    for (auto& face : faces)
        out.push_back({value(text(card, "id")), int64_t(out.size()), value(text(face, "name")), value(text(face, "flavor_name")), value(text(face, "mana_cost")),
                       value(text(face, "type_line")), value(stats(face)), value(text(face, "oracle_text")), value(text(face, "flavor_text"))});
    return out;
}
