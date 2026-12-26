#include "files.h"

#include <zlib.h>

#include <algorithm>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <utility>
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

[[noreturn]] void damaged(const std::string& name) { throw std::runtime_error("the file is damaged or cut off: " + name); }

/// Bytes, one piece after the other; an empty piece is the end.
class Bytes {
public:
    virtual ~Bytes() = default;
    virtual std::string_view next() = 0;
};

class FileBytes : public Bytes {
public:
    explicit FileBytes(const FilePart& part) : in(part.path, std::ios::binary), left(part.size), name(part.name), piece(PIECE) {
        if (!in.seekg((std::streamoff)part.start)) throw std::runtime_error("can't open " + part.name);
    }
    std::string_view next() override {
        in.read(piece.data(), (std::streamsize)std::min<uint64_t>(left, piece.size()));
        auto n = (uint64_t)in.gcount();
        if (!n && left && left != UINT64_MAX) damaged(name);
        if (left != UINT64_MAX) left -= n;
        return {piece.data(), (size_t)n};
    }

private:
    std::ifstream in;
    uint64_t left;
    std::string name;
    std::vector<char> piece;
};

/// Unpacks what `from` gives: with a gzip head, or bare as in a zip.
class Unpacked : public Bytes {
public:
    Unpacked(std::unique_ptr<Bytes> from, std::string_view first, bool bare, const std::string& name) : from(std::move(from)), name(name), piece(PIECE) {
        give(first);
        if (inflateInit2(&z, bare ? -MAX_WBITS : 16 + MAX_WBITS) != Z_OK) throw std::runtime_error("no memory to unpack " + name);
    }
    ~Unpacked() override { inflateEnd(&z); }
    std::string_view next() override {
        while (!ended) {
            if (!z.avail_in) give(from->next());
            if (!z.avail_in) damaged(name);
            z.next_out = (Bytef*)piece.data();
            z.avail_out = (uInt)piece.size();
            int result = inflate(&z, Z_NO_FLUSH);
            if (result != Z_OK && result != Z_STREAM_END) damaged(name);
            ended = result == Z_STREAM_END;
            if (size_t n = piece.size() - z.avail_out) return {piece.data(), n};
        }
        return {};
    }

private:
    void give(std::string_view bytes) {
        z.next_in = (Bytef*)bytes.data();
        z.avail_in = (uInt)bytes.size();
    }
    std::unique_ptr<Bytes> from;
    std::string name;
    std::vector<char> piece;
    z_stream z{};
    bool ended = false;
};

/// Hands out a piece that was already taken, then the rest.
class Again : public Bytes {
public:
    Again(std::unique_ptr<Bytes> from, std::string_view first) : from(std::move(from)), first(first) {}
    std::string_view next() override { return first.empty() ? from->next() : std::exchange(first, {}); }

private:
    std::unique_ptr<Bytes> from;
    std::string_view first;
};

/// The file's contents, unpacked from its zip and from gzip.
std::unique_ptr<Bytes> open(const FilePart& part) {
    std::unique_ptr<Bytes> bytes = std::make_unique<FileBytes>(part);
    if (part.deflated) bytes = std::make_unique<Unpacked>(std::move(bytes), "", true, part.name);
    auto first = bytes->next();
    if (first.starts_with("\x1f\x8b")) return std::make_unique<Unpacked>(std::move(bytes), first, false, part.name);
    return std::make_unique<Again>(std::move(bytes), first);
}

}  // namespace

std::vector<FilePart> parts(const std::string& file) {
    FilePart whole(file);
    std::ifstream in(file, std::ios::binary);
    if (!in) throw std::runtime_error("can't open " + whole.name);
    auto read = [&](uint64_t at, uint64_t size) {
        std::string out(size, 0);
        if (!in.seekg((std::streamoff)at).read(out.data(), (std::streamsize)size)) damaged(whole.name);
        return out;
    };
    auto number = [&](std::string_view bytes, size_t at, int size) {
        if (at + size > bytes.size()) damaged(whole.name);
        uint64_t out = 0;
        while (size--) out = out << 8 | (unsigned char)bytes[at + size];
        return out;
    };
    char head[4] = {};
    in.read(head, 4);
    if (std::string_view(head, 4) != "PK\3\4") return {whole};

    // the list of what is in it is at the end, and where that is is written at the very end, before a remark
    auto size = (uint64_t)in.seekg(0, std::ios::end).tellg(), tail = std::min<uint64_t>(size, 22 + 0xffff);
    auto end = read(size - tail, tail);
    size_t at = end.rfind("PK\5\6");
    if (at == end.npos) damaged(whole.name);
    uint64_t count = number(end, at + 10, 2), length = number(end, at + 12, 4), start = number(end, at + 16, 4);
    if (count == 0xffff || length == 0xffffffff || start == 0xffffffff) throw std::runtime_error(whole.name + " is over 4 GB: make smaller ones");
    if (start + length > size) damaged(whole.name);
    auto list = read(start, length);
    std::vector<FilePart> out;
    for (at = 0; count--;) {
        if (list.compare(at, 4, "PK\1\2") != 0) damaged(whole.name);
        auto how = number(list, at + 10, 2), packed = number(list, at + 20, 4), nameSize = number(list, at + 28, 2), local = number(list, at + 42, 4);
        auto name = list.substr(at + 46, nameSize);
        at += 46 + nameSize + number(list, at + 30, 2) + number(list, at + 32, 2);
        if (name.ends_with('/') || name.starts_with("__MACOSX/")) continue;
        if (how != 0 && how != 8) throw std::runtime_error(whole.name + " is packed in a way the app can't read");
        FilePart part(file);
        part.name = name.substr(name.rfind('/') + 1);
        part.size = packed;
        part.deflated = how == 8;
        auto before = read(local, 30);
        part.start = local + 30 + number(before, 26, 2) + number(before, 28, 2);
        out.push_back(part);
    }
    return out;
}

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

void readList(const FilePart& file, const std::string& list, const std::function<bool(const std::string&)>& start,
              const std::function<void(const Json&)>& each) {
    auto in = open(file);
    simdjson::dom::parser parser;
    std::string head, object;
    const std::string opening = "\"" + list + "\":[";
    bool inList = false, inText = false, escaped = false, ended = false;
    int depth = 0;
    for (std::string_view piece; !(piece = in->next()).empty();) {
        size_t at = 0;
        if (!inList) {
            head += piece;
            size_t found = head.find(opening);
            if (found == head.npos) {
                if (head.size() > (1 << 20)) damaged(file.name);
                continue;
            }
            size_t key = head.find("\"createdAt\":\"");
            if (key == head.npos || key > found) damaged(file.name);
            key += 13;
            if (!start(head.substr(key, head.find('"', key) - key))) return;
            inList = true;
            at = piece.size() - (head.size() - found - opening.size());
        }
        for (; at < piece.size() && !ended; at++) {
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
                if (parser.parse(object).get(parsed) != simdjson::SUCCESS) damaged(file.name);
                each(parsed);
                object.clear();
            }
        }
    }
    if (!ended) damaged(file.name);
}
