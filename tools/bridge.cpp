// Lets a web page on a computer talk to the app's own database code: one request a line, one answer a line.
// bridge <catalog.db> <mine.db> <sql folder>, then lines like: query {"sql": ...}   or: change {"id": ..., "steps": ...}
// or: save <file>, restore <file>, or with a folder and a file with a key as well: git {"do": ...} (Core/git/remote.h).
// bridge key <file> makes such a key and says what to give the server.
#include "catalog/screens.h"
#include "git/remote.h"

#include <fstream>
#include <iostream>
#include <memory>
#include <sstream>

int main(int count, char** words) {
    if (count == 3) {
        auto key = SshKey::make();
        std::ofstream(words[2]) << key.secret;
        std::cout << key.shown << std::endl;
        return 0;
    }
    Screens screens(words[1], words[2], words[3]);
    std::unique_ptr<Remote> remote;
    std::stringstream secret;
    if (count > 5) {
        remote = std::make_unique<Remote>(words[4]);
        secret << std::ifstream(words[5]).rdbuf();
    }
    for (std::string line; std::getline(std::cin, line);) {
        try {
            auto request = line.substr(line.find(' ') + 1);
            std::string answer = "{}";
            if (line.starts_with("query ")) answer = screens.query(request);
            else if (line.starts_with("change ")) answer = screens.change(request);
            else if (line.starts_with("git ") && remote) answer = remote->ask(request, secret.str());
            else if (line.starts_with("save ")) screens.save(request);
            else if (line.starts_with("restore ")) screens.restore(request);
            std::cout << "ok " << answer << std::endl;
        } catch (const std::exception& e) {
            std::cout << "error " << e.what() << std::endl;
        }
    }
}
