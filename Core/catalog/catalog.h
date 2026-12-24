// The card catalogue on the phone: Scryfall's cards, Cardmarket's listings and prices, and which belongs to which.
// Built from the files both publish daily. Everything in it can be thrown away and made again.
#pragma once
#include "database.h"

#include <functional>
#include <string>

class Catalog {
public:
    /// `sqlFolder` holds the .sql files and card-tags.txt from Core/catalog/sql.
    Catalog(const std::string& catalogFile, const std::string& mineFile, const std::string& sqlFolder);

    /// Downloaded files; leave out what didn't change.
    struct Files {
        std::string cards, products, prices, tags;
        /// When the cards and the tags were made, to know later whether there are newer ones: about("cards.made"), about("tags.made").
        std::string cardsMade, tagsMade;
    };
    /// Reads the files and brings links, search and prices up to date, all or nothing: when the app is closed half-way, the old
    /// catalogue is still there and the update can be started again. `step` hears what is being done.
    void update(const Files& files, const std::function<void(const std::string&)>& step = {});

    /// The scanner's list of cards (see cards/card_list.h). Returns how many.
    size_t writeCardList(const std::string& file);

    std::string about(const std::string& key);
    Database& database() { return db; }

private:
    void importCards(const std::string& file);
    void importProducts(const std::string& file);
    void importPrices(const std::string& file);
    void importTags(const std::string& file);
    void link();
    void refreshSearch();
    void refreshPrices();
    void keepPriceHistory();
    std::string script(const std::string& name) const;
    void remember(const std::string& key, const std::string& value);

    Database db;
    std::string sqlFolder;
};
