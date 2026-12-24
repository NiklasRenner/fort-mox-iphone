#include "screens.h"

#include "names.h"
#include "simdjson.h"

#include <fstream>
#include <sstream>
#include <stdexcept>
#include <vector>

namespace {

using Json = simdjson::dom::element;

struct Done {
    int64_t row;
    int count;
};

void quote(std::string& out, std::string_view text) {
    out += '"';
    for (unsigned char c : text)
        if (c == '"' || c == '\\') out += '\\', out += (char)c;
        else if (c == '\n') out += "\\n";
        else if (c < 0x20) {
            char code[8];
            snprintf(code, sizeof code, "\\u%04x", c);
            out += code;
        } else out += (char)c;
    out += '"';
}

/// Not called bind: with a vector among its arguments, std::bind would be picked instead.
void bindValues(Statement& s, const Json& request, const std::vector<Done>& done = {}) {
    simdjson::dom::object params;
    if (request["params"].get(params) != simdjson::SUCCESS) return;
    for (auto [name, value] : params) {
        int at = sqlite3_bind_parameter_index(s.raw(), (":" + std::string(name)).c_str());
        if (!at) continue;
        if (value.is_null()) s.bind(at, nullptr);
        else if (value.is_bool()) s.bind(at, bool(value));
        else if (value.is_int64()) s.bind(at, int64_t(value));
        else if (value.is_double()) s.bind(at, double(value));
        else if (value.is_string()) s.bind(at, std::string_view(value));
        else if (value.is_array()) s.bind(at, simdjson::minify(value));  // for json_each
        else {
            uint64_t step;
            if (value["step"].get(step) != simdjson::SUCCESS || step >= done.size()) throw std::runtime_error("can't use the value of " + std::string(name));
            s.bind(at, done[step].row);
        }
    }
}

std::string sql(const Json& request) {
    std::string_view text;
    if (request["sql"].get(text) != simdjson::SUCCESS) throw std::runtime_error("no sql in the request");
    return std::string(text);
}

Json parse(simdjson::dom::parser& parser, const std::string& request) {
    Json out;
    if (parser.parse(request).get(out) != simdjson::SUCCESS) throw std::runtime_error("the request isn't JSON");
    return out;
}

}  // namespace

Screens::Screens(const std::string& catalogFile, const std::string& mineFile, const std::string& sqlFolder) : reader(catalogFile), writer(mineFile) {
    std::ifstream in(sqlFolder + "/views.sql");
    std::stringstream views;
    views << in.rdbuf();
    reader.attach(mineFile, "mine");
    names::addTo(reader);
    reader.run(views.str());
    reader.run("PRAGMA query_only = ON");
    writer.run("PRAGMA synchronous = FULL");
    writer.attach(catalogFile, "catalog");
}

std::string Screens::query(const std::string& request) {
    std::lock_guard lock(reading);
    simdjson::dom::parser parser;
    auto asked = parse(parser, request);
    auto s = reader.prepare(sql(asked));
    bindValues(s, asked);
    int columns = sqlite3_column_count(s.raw());
    std::string out = "{\"columns\":[";
    for (int i = 0; i < columns; i++) {
        if (i) out += ',';
        quote(out, sqlite3_column_name(s.raw(), i));
    }
    out += "],\"rows\":[";
    for (bool first = true; s.step(); first = false) {
        out += first ? "[" : ",[";
        for (int i = 0; i < columns; i++) {
            if (i) out += ',';
            switch (sqlite3_column_type(s.raw(), i)) {
                case SQLITE_NULL: out += "null"; break;
                case SQLITE_TEXT: quote(out, {(const char*)sqlite3_column_text(s.raw(), i), (size_t)sqlite3_column_bytes(s.raw(), i)}); break;
                default: out += (const char*)sqlite3_column_text(s.raw(), i);
            }
        }
        out += ']';
    }
    s.reset();
    return out + "]}";
}

void Screens::save(const std::string& file) {
    std::lock_guard lock(writing);
    backup::save(writer, file);
}

void Screens::restore(const std::string& file) {
    std::lock_guard lock(writing);
    backup::restore(writer, file);
}

std::string Screens::change(const std::string& request) {
    std::lock_guard lock(writing);
    simdjson::dom::parser parser;
    auto asked = parse(parser, request);
    std::string_view id;
    simdjson::dom::array steps;
    if (asked["id"].get(id) != simdjson::SUCCESS || asked["steps"].get(steps) != simdjson::SUCCESS) throw std::runtime_error("no id or steps in the request");
    std::string out;
    writer.transaction([&] {
        writer.change("DELETE FROM done_change WHERE done_at < DATETIME('now', '-7 days')");
        out = writer.value("SELECT result FROM done_change WHERE id = ?", id);
        if (!out.empty()) return;
        std::vector<Done> done;
        for (auto step : steps) {
            auto s = writer.prepare(sql(step));
            bindValues(s, step, done);
            int before = sqlite3_total_changes(writer.raw());
            s.run();
            done.push_back({sqlite3_last_insert_rowid(writer.raw()), sqlite3_total_changes(writer.raw()) - before});
        }
        out = "[";
        for (auto& d : done) out += (out.size() > 1 ? "," : "") + ("{\"row\":" + std::to_string(d.row)) + ",\"count\":" + std::to_string(d.count) + "}";
        out += "]";
        writer.change("INSERT INTO done_change (id, done_at, result) VALUES (?, DATETIME('now'), ?)", id, out);
    });
    return out;
}
