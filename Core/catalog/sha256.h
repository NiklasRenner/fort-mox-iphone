// SHA-256, for SQL as sha256(text): what mine.sql makes the keys of bought cards with.
#pragma once
#include "database.h"

namespace sha256 {

/// In small hexadecimal digits.
std::string of(std::string_view text);
void addTo(Database& db);

}  // namespace sha256
