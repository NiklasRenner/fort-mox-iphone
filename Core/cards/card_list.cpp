#include "card_list.h"

#include "recognition/text.h"

#include <algorithm>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <tuple>

namespace {

constexpr size_t FIELDS = 11;

/// Letters with accents, which the text reader gives without them.
const std::pair<const char*, const char*> ACCENTS[] = {
    {"a", "ÀÁÂÃÄÅàáâãäåĀāĂăĄąǍǎǞǟǠǡǺǻȀȁȂȃȦȧ"},
    {"c", "ÇçĆćĈĉĊċČč"},
    {"d", "Ďď"},
    {"e", "ÈÉÊËèéêëĒēĔĕĖėĘęĚěȄȅȆȇȨȩ"},
    {"g", "ĜĝĞğĠġĢģǦǧǴǵ"},
    {"h", "ĤĥȞȟ"},
    {"i", "ÌÍÎÏìíîïĨĩĪīĬĭĮįİǏǐȈȉȊȋ"},
    {"j", "Ĵĵǰ"},
    {"k", "ĶķǨǩ"},
    {"l", "ĹĺĻļĽľ"},
    {"n", "ÑñŃńŅņŇňǸǹ"},
    {"o", "ÒÓÔÕÖòóôõöŌōŎŏŐőƠơǑǒǪǫǬǭȌȍȎȏȪȫȬȭȮȯȰȱ"},
    {"r", "ŔŕŖŗŘřȐȑȒȓ"},
    {"s", "ŚśŜŝŞşŠšȘș"},
    {"t", "ŢţŤťȚț"},
    {"u", "ÙÚÛÜùúûüŨũŪūŬŭŮůŰűŲųƯưǓǔǕǖǗǘǙǚǛǜȔȕȖȗ"},
    {"w", "Ŵŵ"},
    {"y", "ÝýÿŶŷŸȲȳ"},
    {"z", "ŹźŻżŽž"},
};

std::string nameKey(const std::string& name) {
    static const auto plain = [] {
        std::unordered_map<std::string, std::string> out;
        for (auto& [letter, accented] : ACCENTS)
            for (std::string_view rest = accented; !rest.empty(); rest.remove_prefix(2)) out[std::string(rest.substr(0, 2))] = letter;
        return out;
    }();
    std::string without;
    for (size_t i = 0; i < name.size(); i++) {
        auto it = plain.find(name.substr(i, 2));
        if (it != plain.end()) without += it->second, i++;
        else without += name[i];
    }
    return fortmox::plainLetters(without);
}

std::vector<std::string> split(const std::string& line) {
    std::vector<std::string> out(1);
    for (char c : line)
        if (c == '\t') out.emplace_back();
        else out.back() += c;
    return out;
}

}  // namespace

CardList::CardList(const std::string& listFile, Fetch fetch, Prepare prepare) : fetch(std::move(fetch)), prepare(std::move(prepare)) {
    std::ifstream in(listFile);
    for (std::string line; std::getline(in, line);) {
        auto f = split(line);
        if (f.size() != FIELDS) throw std::runtime_error("the card list is damaged");
        fortmox::Card c{f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], !f[9].empty(), f[10] == "1"};
        size_t at = cards.size();
        byId[c.id] = at;
        byNumber[c.set + " " + c.number] = at;
        if (c.scannable) {
            byOracle[c.oracle].push_back(at);
            for (auto* name : {&c.name, &c.flavorName}) {
                if (name->empty() || (name == &c.flavorName && *name == c.name)) continue;
                auto& same = byName[*name];
                same.push_back(at);
                if (same.size() > 1) continue;
                std::vector<std::string> parts{*name};
                if (name->find(" // ") != std::string::npos)
                    for (size_t from = 0, to; from < name->size(); from = to + 4) {
                        to = std::min(name->find(" // ", from), name->size());
                        parts.push_back(name->substr(from, to - from));
                    }
                for (auto& part : parts)
                    if (auto key = nameKey(part); key.size() >= 2) {
                        auto& full = keys[key];
                        if (std::find(full.begin(), full.end(), *name) == full.end()) full.push_back(*name);
                    }
            }
        }
        cards.push_back({std::move(c), f[8], f[9]});
    }
    if (cards.empty()) throw std::runtime_error("the card list is empty");
}

const fortmox::Card* CardList::find(const std::string& id) const {
    auto it = byId.find(id);
    return it == byId.end() ? nullptr : &cards[it->second].card;
}

const fortmox::Card* CardList::find(const std::string& set, const std::string& number) const {
    auto it = byNumber.find(set + " " + number);
    return it == byNumber.end() ? nullptr : &cards[it->second].card;
}

std::vector<const fortmox::Card*> CardList::named(const std::string& name, size_t limit) const {
    std::vector<const fortmox::Card*> out;
    if (auto it = byName.find(name); it != byName.end())
        for (size_t i = 0; i < std::min(limit, it->second.size()); i++) out.push_back(&cards[it->second[i]].card);
    return out;
}

std::vector<const fortmox::Card*> CardList::printings(const std::string& oracle) const {
    std::vector<const fortmox::Card*> out;
    if (auto it = byOracle.find(oracle); it != byOracle.end())
        for (size_t i : it->second) out.push_back(&cards[i].card);
    return out;
}

std::string CardList::address(const std::string& key) const {
    auto it = byId.find(fortmox::printingOf(key));
    if (it == byId.end()) return {};
    return fortmox::isBack(key) ? cards[it->second].back : cards[it->second].front;
}

cv::Mat CardList::picture(const std::string& key) {
    auto from = address(key);
    return from.empty() ? cv::Mat() : fetch(key, from);
}

void CardList::soon(const std::vector<std::string>& wanted) {
    std::vector<std::pair<std::string, std::string>> out;
    for (auto& key : wanted)
        if (auto from = address(key); !from.empty()) out.emplace_back(key, from);
    prepare(out);
}
