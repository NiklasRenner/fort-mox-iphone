// A copy of everything of yours in one file, and going back to one. The file is itself a small database.
#pragma once
#include "database.h"

#include <string>

namespace backup {

struct Contents {
    int64_t cards = 0, decks = 0, orders = 0;
};

/// Writes a copy of `mine` to a new file, also while the app is in use.
void save(Database& mine, const std::string& file);

/// What a copy holds. Throws when it isn't one or is damaged.
Contents look(const std::string& file);

/// Puts a copy in place of what `mine` holds: all of it or, whatever goes wrong, nothing. Copies from older versions of the app
/// may lack tables or columns.
void restore(Database& mine, const std::string& file);

}  // namespace backup
