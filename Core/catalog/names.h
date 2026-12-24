// How card names are compared and what they say, in one place. The same rules as the desktop app's CardNames and Treatments.
#pragma once
#include <optional>
#include <string>
#include <string_view>

class Database;

namespace names {

std::string lower(std::string_view text);

// Scryfall
/// "Fire // Ice" is compared by its front face, "fire".
std::string cardName(std::string_view name);
/// CARD, TOKEN or ART_SERIES.
const char* cardKind(std::string_view typeLine, std::string_view layout);
/// The special foil among a printing's promo types ("silverfoil,scroll" -> silverfoil).
std::optional<std::string> specialFoil(std::string_view promoTypes);

// Cardmarket
/// The name without " (V.2)", lower case.
std::string listingBase(std::string_view name);
/// What it is compared by: "Swamp (V.2)" -> "swamp", "Angel Token (White 4/4)" -> "angel", "Fire // Ice" -> "fire".
std::string listingName(std::string_view name);
/// The n of "(V.n)": which of a set's printings of the name, in collector number order.
std::optional<int> listingVersion(std::string_view name);
bool listingIsToken(std::string_view name);
/// CARD, TOKEN, NON_CARD or ART_SERIES.
const char* listingKind(std::string_view name);

/// Makes these available in SQL: listing_name, listing_base, listing_version, listing_is_token, listing_kind and
/// foil_label (the words for a special foil's code, or "foil").
void addTo(Database& db);

}  // namespace names
