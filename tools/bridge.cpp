// Lets a web page on a computer talk to the app's own database code: one request a line, one answer a line.
// bridge <catalog.db> <mine.db> <sql folder>, then lines like: query {"sql": ...}   or: change {"id": ..., "steps": ...}
// or: save <file>, restore <file>
#include "catalog/screens.h"

#include <iostream>

int main(int, char** words) {
    Screens screens(words[1], words[2], words[3]);
    for (std::string line; std::getline(std::cin, line);) {
        try {
            auto request = line.substr(line.find(' ') + 1);
            std::string answer = "{}";
            if (line.starts_with("query ")) answer = screens.query(request);
            else if (line.starts_with("change ")) answer = screens.change(request);
            else if (line.starts_with("save ")) screens.save(request);
            else if (line.starts_with("restore ")) screens.restore(request);
            std::cout << "ok " << answer << std::endl;
        } catch (const std::exception& e) {
            std::cout << "error " << e.what() << std::endl;
        }
    }
}
