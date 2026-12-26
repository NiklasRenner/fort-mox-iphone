// Builds the catalogue on a computer, to compare it with the desktop app's and to time it.
// build_catalog <catalog.db> <mine.db> <sql folder> [cards=file] [products=file] [prices=file]... [tags=file] [past=file]... [list=file]
#include "catalog/catalog.h"

#include <chrono>
#include <iostream>

int main(int count, char** words) {
    using Clock = std::chrono::steady_clock;
    Catalog catalog(words[1], words[2], words[3]);
    std::vector<Catalog::Files> runs(1);
    std::string list;
    std::vector<std::string> past;
    for (int i = 4; i < count; i++) {
        std::string word = words[i], kind = word.substr(0, word.find('=')), file = word.substr(kind.size() + 1);
        if (kind == "cards") runs[0].cards = file;
        else if (kind == "products") runs[0].products = file;
        else if (kind == "tags") runs[0].tags = file;
        else if (kind == "list") list = file;
        else if (kind == "past") past.push_back(file);
        else if (runs.back().prices.empty()) runs.back().prices = file;
        else runs.push_back({"", "", file, ""});
    }
    if (!past.empty()) {
        auto start = Clock::now();
        auto read = catalog.importPastPrices(past);
        std::cout << read.days << " days added (" << read.first << " to " << read.last << "), " << read.known << " files known, " << read.unread.size() << " not read, "
                  << std::chrono::duration<double>(Clock::now() - start).count() << " s\n";
        for (auto& name : read.unread) std::cout << "  not read: " << name << "\n";
    }
    for (auto& files : runs) {
        auto start = Clock::now(), last = start;
        auto seconds = [&](auto from) { return std::chrono::duration<double>(Clock::now() - from).count(); };
        catalog.update(files, [&](const std::string& what) {
            std::cout << "  " << seconds(last) << " s\n" << what;
            last = Clock::now();
        });
        std::cout << "  " << seconds(last) << " s\nall " << seconds(start) << " s, prices " << catalog.about("prices.latest") << " against " << catalog.about("prices.previous") << "\n";
    }
    if (!list.empty()) std::cout << catalog.writeCardList(list) << " cards listed\n";
}
