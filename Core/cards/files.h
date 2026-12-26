// Reads the files that Scryfall and Cardmarket publish piece by piece, so that a phone never holds a whole one in memory.
#pragma once
#include "simdjson.h"

#include <functional>
#include <string>
#include <string_view>
#include <vector>

using Json = simdjson::dom::element;

/// Scryfall's files: one JSON object per line, gzipped or not. Throws when the file is damaged or cut off.
void readLines(const std::string& file, const std::function<void(const Json&)>& each);

/// A file, or one of those in a zip.
struct FilePart {
    FilePart(const std::string& path) : path(path) {}
    std::string path;
    /// Its own name, to tell you about it.
    std::string name = path.substr(path.rfind('/') + 1);
    /// Where a zip holds it, still packed.
    uint64_t start = 0, size = UINT64_MAX;
    bool deflated = false;
};
/// What a zip holds; any other file is just itself. Throws when the zip is damaged.
std::vector<FilePart> parts(const std::string& file);

/// Cardmarket's files, gzipped or not: {"createdAt": ..., "<list>": [{...}, {...}]}. `start` gets the date the file was made
/// and returns false to stop there. Throws when the file is damaged or cut off.
void readList(const FilePart& file, const std::string& list, const std::function<bool(const std::string& createdAt)>& start,
              const std::function<void(const Json&)>& each);
