#include "files.h"

#include <zlib.h>

#include <algorithm>
#include <memory>
#include <stdexcept>
#include <vector>

namespace {

constexpr size_t LONGEST_LINE = 8 << 20, PIECE = 1 << 18;

class Input {
public:
    explicit Input(const std::string& name) : name(name), file(gzopen(name.c_str(), "rb"), gzclose) {
        if (!file) throw std::runtime_error("can't open " + name);
        gzbuffer(file.get(), PIECE);
    }
    gzFile get() { return file.get(); }
    void checkEnd() {
        int error = Z_OK;
        gzerror(file.get(), &error);
        if (error != Z_OK || !gzeof(file.get())) damaged();
    }
    [[noreturn]] void damaged() { throw std::runtime_error("the file is damaged or cut off: " + name.substr(name.rfind('/') + 1)); }

private:
    std::string name;
    std::unique_ptr<gzFile_s, int (*)(gzFile)> file;
};

}  // namespace

void readLines(const std::string& name, const std::function<void(const Json&)>& each) {
    Input in(name);
    simdjson::dom::parser parser;
    std::vector<char> line(LONGEST_LINE + simdjson::SIMDJSON_PADDING);
    while (gzgets(in.get(), line.data(), (int)LONGEST_LINE)) {
        if (line[0] != '{') continue;
        std::string_view json(line.data());
        size_t length = json.find_last_of('}');
        Json object;
        if (length == json.npos || parser.parse(line.data(), length + 1, false).get(object) != simdjson::SUCCESS) in.damaged();
        each(object);
    }
    in.checkEnd();
}

void readList(const std::string& name, const std::string& list, const std::function<bool(const std::string&)>& start,
              const std::function<void(const Json&)>& each) {
    Input in(name);
    simdjson::dom::parser parser;
    std::string head, object;
    std::vector<char> piece(PIECE);
    const std::string opening = "\"" + list + "\":[";
    bool inList = false, inText = false, escaped = false, ended = false;
    int depth = 0;
    for (int n; (n = gzread(in.get(), piece.data(), (unsigned)piece.size())) > 0;) {
        size_t at = 0;
        if (!inList) {
            head.append(piece.data(), n);
            size_t found = head.find(opening);
            if (found == head.npos) {
                if (head.size() > (1 << 20)) in.damaged();
                continue;
            }
            size_t key = head.find("\"createdAt\":\"");
            if (key == head.npos || key > found) in.damaged();
            key += 13;
            if (!start(head.substr(key, head.find('"', key) - key))) return;
            inList = true;
            at = n - (head.size() - found - opening.size());
        }
        for (; at < (size_t)n && !ended; at++) {
            char c = piece[at];
            if (depth == 0 && c != '{') {
                ended = c == ']';
                continue;
            }
            object += c;
            if (inText) {
                if (escaped) escaped = false;
                else if (c == '\\') escaped = true;
                else if (c == '"') inText = false;
            } else if (c == '"') inText = true;
            else if (c == '{') depth++;
            else if (c == '}' && --depth == 0) {
                Json parsed;
                if (parser.parse(object).get(parsed) != simdjson::SUCCESS) in.damaged();
                each(parsed);
                object.clear();
            }
        }
    }
    if (!ended) in.damaged();
    in.checkEnd();
}
