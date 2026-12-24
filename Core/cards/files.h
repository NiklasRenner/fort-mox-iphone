// Reads the files that Scryfall and Cardmarket publish piece by piece, so that a phone never holds a whole one in memory.
#pragma once
#include "simdjson.h"

#include <functional>
#include <string>
#include <string_view>

using Json = simdjson::dom::element;

/// Scryfall's files: one JSON object per line, gzipped or not. Throws when the file is damaged or cut off.
void readLines(const std::string& file, const std::function<void(const Json&)>& each);

/// Cardmarket's files: {"createdAt": ..., "<list>": [{...}, {...}]}. `start` gets the date the file was made and
/// returns false to stop there. Throws when the file is damaged or cut off.
void readList(const std::string& file, const std::string& list, const std::function<bool(const std::string& createdAt)>& start,
              const std::function<void(const Json&)>& each);
