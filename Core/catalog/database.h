// A thin layer over SQLite, for the catalogue and for the screens.
#pragma once
#include <sqlite3.h>

#include <cmath>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>

class Statement {
public:
    explicit Statement(sqlite3_stmt* s) : s(s) {}

    void bind(int at, std::nullptr_t) { sqlite3_bind_null(s, at); }
    void bind(int at, int64_t value) { sqlite3_bind_int64(s, at, value); }
    void bind(int at, int value) { sqlite3_bind_int64(s, at, value); }
    void bind(int at, bool value) { sqlite3_bind_int64(s, at, value); }
    void bind(int at, double value) { sqlite3_bind_double(s, at, value); }
    void bind(int at, std::string_view value) { sqlite3_bind_text(s, at, value.data() ? value.data() : "", (int)value.size(), SQLITE_TRANSIENT); }
    void bind(int at, const char* value) { bind(at, std::string_view(value)); }
    void bind(int at, const std::string& value) { bind(at, std::string_view(value)); }
    template <class T> void bind(int at, const std::optional<T>& value) { value ? bind(at, *value) : bind(at, nullptr); }

    /// Runs the statement with these values, in order.
    template <class... Values> void run(const Values&... values) {
        int at = 0;
        (bind(++at, values), ...);
        while (step()) {}
        reset();
    }

    bool step();
    void reset();
    std::string text(int column) const;
    int64_t integer(int column) const { return sqlite3_column_int64(s, column); }
    sqlite3_stmt* raw() const { return s; }

private:
    sqlite3_stmt* s;
};

class Database {
public:
    /// Opens (and if need be creates) a database file; `readOnly` refuses every change.
    explicit Database(const std::string& file, bool readOnly = false);
    /// Adds a second file; its tables can be named without a prefix.
    void attach(const std::string& file, const std::string& name);

    /// Runs a script of any number of statements.
    void run(const std::string& script);
    /// A statement, kept ready for the next time it is asked for.
    Statement prepare(const std::string& sql);
    /// Lets go of the kept statements, so that a file can be detached.
    void forget() { kept.clear(); }
    /// The first column of the first row, "" when there is none.
    template <class... Values> std::string value(const std::string& sql, const Values&... values) {
        auto s = prepare(sql);
        int at = 0;
        (s.bind(++at, values), ...);
        std::string out = s.step() ? s.text(0) : "";
        s.reset();
        return out;
    }
    template <class... Values> void change(const std::string& sql, const Values&... values) { prepare(sql).run(values...); }

    /// All or nothing: whatever stops the work, a crash included, leaves the files as they were. Change one file per call.
    void transaction(const std::function<void()>& work);

    /// Makes a C++ function of one text value usable in SQL.
    void function(const char* name, void (*f)(sqlite3_context*, int, sqlite3_value**));
    /// Lets another thread stop a statement that is running.
    void interrupt() { sqlite3_interrupt(db.get()); }
    sqlite3* raw() { return db.get(); }

private:
    struct Close {
        void operator()(sqlite3* d) const { sqlite3_close_v2(d); }
        void operator()(sqlite3_stmt* s) const { sqlite3_finalize(s); }
    };
    std::unique_ptr<sqlite3, Close> db;
    std::unordered_map<std::string, std::unique_ptr<sqlite3_stmt, Close>> kept;
};
