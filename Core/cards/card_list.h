// The scanner's own list of printings, made on the phone from Scryfall's daily file.
#pragma once
#include "recognition/recognition.h"

#include <functional>
#include <unordered_map>

/// Reads Scryfall's "default cards" file (one card per line, gzipped) and writes the few facts the scanner needs to a
/// text file, newest printing first. Returns how many printings it wrote. Throws when the file is damaged.
size_t writeCardList(const std::string& scryfallFile, const std::string& listFile);

/// The list in memory. Pictures come from `fetch`, which the app fills in: it gets a key and the picture's address.
class CardList : public fortmox::CardSource {
public:
    using Fetch = std::function<cv::Mat(const std::string& key, const std::string& address)>;
    using Prepare = std::function<void(const std::vector<std::pair<std::string, std::string>>& keysAndAddresses)>;
    CardList(const std::string& listFile, Fetch fetch, Prepare prepare);

    const fortmox::Card* find(const std::string& id) const override;
    const fortmox::Card* find(const std::string& set, const std::string& number) const override;
    std::vector<const fortmox::Card*> named(const std::string& name, size_t limit) const override;
    std::vector<const fortmox::Card*> printings(const std::string& oracle) const override;
    const std::map<std::string, std::vector<std::string>>& nameKeys() const override { return keys; }
    cv::Mat picture(const std::string& key) override;
    void soon(const std::vector<std::string>& keys) override;

    std::string address(const std::string& key) const;
    size_t size() const { return cards.size(); }

private:
    struct Entry {
        fortmox::Card card;
        std::string front, back;
    };
    template <class Value> using Lookup = std::unordered_map<std::string, Value>;
    Fetch fetch;
    Prepare prepare;
    std::vector<Entry> cards;
    Lookup<size_t> byId, byNumber;
    Lookup<std::vector<size_t>> byOracle, byName;
    std::map<std::string, std::vector<std::string>> keys;
};
