#include "names.h"

#include "database.h"

#include <cstring>

namespace names {
namespace {

/// Scryfall's code and the words for it, most telling first.
const std::pair<const char*, const char*> FOILS[] = {
    {"doublerainbow", "double rainbow foil"}, {"surgefoil", "surge foil"}, {"silverfoil", "silver foil"},
    {"ripplefoil", "ripple foil"}, {"galaxyfoil", "galaxy foil"}, {"rainbowfoil", "rainbow foil"}, {"halofoil", "halo foil"},
    {"textured", "textured foil"}, {"stepandcompleat", "step-and-compleat foil"}, {"fracturefoil", "fracture foil"},
    {"raisedfoil", "raised foil"}, {"manafoil", "mana foil"}, {"gilded", "gilded foil"}, {"confettifoil", "confetti foil"},
    {"neonink", "neon ink foil"}, {"oilslick", "oil slick foil"}, {"invisibleink", "invisible ink foil"},
    {"facetfoil", "facet foil"}, {"dazzlefoil", "dazzle foil"}, {"dragonscalefoil", "dragon scale foil"},
    {"cosmicfoil", "cosmic foil"}, {"singularityfoil", "singularity foil"}, {"chocobotrackfoil", "chocobo track foil"},
    {"firstplacefoil", "first place foil"}, {"embossed", "embossed foil"},
};

bool has(std::string_view text, std::string_view part) { return text.find(part) != text.npos; }

std::string_view frontFace(std::string_view name) { return name.substr(0, name.find(" // ")); }

/// Where " (V.12)" starts and its number; the start is npos without one.
std::pair<size_t, int> version(std::string_view name) {
    for (size_t at = name.find(" (V."); at != name.npos; at = name.find(" (V.", at + 1)) {
        size_t end = at + 4;
        int number = 0;
        while (end < name.size() && isdigit((unsigned char)name[end])) number = number * 10 + (name[end++] - '0');
        if (end > at + 4 && end < name.size() && name[end] == ')') return {at, number};
    }
    return {name.npos, 0};
}

template <auto F> void inSql(sqlite3_context* c, int, sqlite3_value** values) {
    if (sqlite3_value_type(values[0]) == SQLITE_NULL) return sqlite3_result_null(c);
    std::string_view text((const char*)sqlite3_value_text(values[0]), sqlite3_value_bytes(values[0]));
    auto result = F(text);
    using Result = decltype(result);
    if constexpr (std::is_same_v<Result, bool>) sqlite3_result_int(c, result);
    else if constexpr (std::is_same_v<Result, std::optional<int>>) result ? sqlite3_result_int(c, *result) : sqlite3_result_null(c);
    else if constexpr (std::is_same_v<Result, const char*>) sqlite3_result_text(c, result, -1, SQLITE_STATIC);
    else sqlite3_result_text(c, result.data(), (int)result.size(), SQLITE_TRANSIENT);
}

void foilLabel(sqlite3_context* c, int, sqlite3_value** values) {
    auto* code = (const char*)sqlite3_value_text(values[0]);
    for (auto& [known, words] : FOILS)
        if (code && !strcmp(code, known)) return sqlite3_result_text(c, words, -1, SQLITE_STATIC);
    sqlite3_result_text(c, "foil", -1, SQLITE_STATIC);
}

}  // namespace

/// Latin letters are all that English card names and Cardmarket's product names use.
std::string lower(std::string_view text) {
    std::string out(text);
    for (size_t i = 0; i < out.size(); i++) {
        auto c = (unsigned char)out[i];
        if (c < 0x80) out[i] = (char)(c >= 'A' && c <= 'Z' ? c + 32 : c);
        else if (i + 1 < out.size() && (c & 0xE0) == 0xC0) {
            int letter = (c & 0x1F) << 6 | (out[i + 1] & 0x3F), small = letter;
            if (letter >= 0xC0 && letter <= 0xDE && letter != 0xD7) small = letter + 32;
            else if ((letter >= 0x100 && letter <= 0x12F) || (letter >= 0x132 && letter <= 0x137) || (letter >= 0x14A && letter <= 0x177) || (letter >= 0x1DE && letter <= 0x233)) small = letter | 1;
            else if ((letter >= 0x139 && letter <= 0x148) || (letter >= 0x179 && letter <= 0x17E) || (letter >= 0x1CD && letter <= 0x1DC)) small = letter + (letter & 1);
            else if (letter == 0x178) small = 0xFF;
            else if (letter >= 0x391 && letter <= 0x3A9) small = letter + 32;
            else if (letter >= 0x410 && letter <= 0x42F) small = letter + 32;
            out[i] = (char)(0xC0 | small >> 6);
            out[i + 1] = (char)(0x80 | (small & 0x3F));
            i++;
        }
    }
    return out;
}

std::string cardName(std::string_view name) { return lower(frontFace(name)); }

const char* cardKind(std::string_view typeLine, std::string_view layout) {
    if (layout == "art_series") return "ART_SERIES";
    bool token = lower(typeLine).starts_with("token") || layout == "token" || layout == "double_faced_token" || layout == "emblem";
    return token ? "TOKEN" : "CARD";
}

std::optional<std::string> specialFoil(std::string_view promoTypes) {
    std::string listed = "," + std::string(promoTypes) + ",";
    for (auto& [code, words] : FOILS)
        if (has(listed, "," + std::string(code) + ",")) return code;
    return {};
}

std::string listingBase(std::string_view name) {
    auto base = name.substr(0, version(name).first);
    while (!base.empty() && base.front() == ' ') base.remove_prefix(1);
    while (!base.empty() && base.back() == ' ') base.remove_suffix(1);
    return lower(base);
}

std::optional<int> listingVersion(std::string_view name) {
    auto [at, number] = version(name);
    return at == name.npos ? std::nullopt : std::optional(number);
}

bool listingIsToken(std::string_view name) {
    auto base = listingBase(name);
    return base.ends_with(" token") || has(base, " token (") || has(base, " token //");
}

std::string listingName(std::string_view name) {
    auto base = listingBase(name);
    return listingIsToken(name) ? base.substr(0, base.find(" token")) : std::string(frontFace(base));
}

const char* listingKind(std::string_view name) {
    auto n = lower(name);
    if (n.starts_with("art series:")) return "ART_SERIES";
    for (auto* word : {"online code", "arena code", "filler card", "summary card", "puzzle card"})
        if (has(n, word)) return "NON_CARD";
    if (n.starts_with("bounty:")) return "NON_CARD";
    bool token = n.ends_with(" token") || has(n, " token (") || has(n, " token //") || has(n, " token) //") || n.ends_with(" emblem")
        || has(n, " emblem (") || n.starts_with("emblem ") || n.ends_with(" counter");
    return token ? "TOKEN" : "CARD";
}

void addTo(Database& db) {
    db.function("listing_name", inSql<listingName>);
    db.function("listing_base", inSql<listingBase>);
    db.function("listing_version", inSql<listingVersion>);
    db.function("listing_is_token", inSql<listingIsToken>);
    db.function("listing_kind", inSql<listingKind>);
    db.function("foil_label", foilLabel);
}

}  // namespace names
