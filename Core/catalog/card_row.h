// One Scryfall card as a row of table scryfall_card.
#pragma once
#include "cards/files.h"

#include <cstdint>
#include <string>
#include <variant>
#include <vector>

using Value = std::variant<std::nullptr_t, int64_t, double, std::string>;

/// The columns in the order of `cardRow`.
extern const char* const CARD_COLUMNS;
/// The first ones decide the links between Scryfall and Cardmarket; the rest is only shown or searched.
constexpr size_t LINK_COLUMNS = 32;

std::vector<Value> cardRow(const Json& card);

/// The columns in the order of a row of `faceRows`.
extern const char* const FACE_COLUMNS;
/// What each side or part of the card says, as rows of table card_face. None for a card that says one thing.
std::vector<std::vector<Value>> faceRows(const Json& card);
