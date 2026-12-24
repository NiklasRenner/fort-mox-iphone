#include "database.h"

#include <stdexcept>

/// Says what SQLite has to say about it, and during what.
[[noreturn]] static void fail(sqlite3* db, int result, const std::string& sql) {
    throw std::runtime_error("database: " + std::string(sqlite3_errmsg(db)) + " (" + std::to_string(result) + " " + sqlite3_errstr(result) + ") in " + sql.substr(0, 80));
}

bool Statement::step() {
    int result = sqlite3_step(s);
    if (result == SQLITE_ROW) return true;
    if (result == SQLITE_DONE) {
        reset();  // Apple's SQLite refuses to run a finished statement again without this
        return false;
    }
    try {
        fail(sqlite3_db_handle(s), result, sqlite3_sql(s));
    } catch (...) {
        reset();
        throw;
    }
}

void Statement::reset() {
    sqlite3_reset(s);
    sqlite3_clear_bindings(s);
}

std::string Statement::text(int column) const {
    auto* value = (const char*)sqlite3_column_text(s, column);
    return value ? std::string(value, sqlite3_column_bytes(s, column)) : std::string();
}

Database::Database(const std::string& file, bool readOnly) {
    sqlite3* opened = nullptr;
    int flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX;
    int result = sqlite3_open_v2(file.c_str(), &opened, flags, nullptr);
    db.reset(opened);
    if (result != SQLITE_OK) fail(opened, result, "opening " + file);
    sqlite3_busy_timeout(opened, 30'000);
    run("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON; PRAGMA temp_store = MEMORY; PRAGMA cache_size = -32000;");
    if (readOnly) run("PRAGMA query_only = ON;");
}

void Database::attach(const std::string& file, const std::string& name) {
    change("ATTACH ? AS " + name, file);
    prepare("PRAGMA " + name + ".journal_mode = WAL").run();
    // your own data is flushed to storage with every change; the catalogue can be made again
    prepare("PRAGMA " + name + ".synchronous = FULL").run();
}

void Database::run(const std::string& script) {
    int result = sqlite3_exec(db.get(), script.c_str(), nullptr, nullptr, nullptr);
    if (result != SQLITE_OK) fail(db.get(), result, script);
}

Statement Database::prepare(const std::string& sql) {
    auto& statement = kept[sql];
    if (!statement) {
        sqlite3_stmt* made = nullptr;
        if (int result = sqlite3_prepare_v3(db.get(), sql.c_str(), -1, SQLITE_PREPARE_PERSISTENT, &made, nullptr); result != SQLITE_OK) {
            kept.erase(sql);
            fail(db.get(), result, sql);
        }
        statement.reset(made);
    }
    return Statement(statement.get());
}

void Database::transaction(const std::function<void()>& work) {
    run("BEGIN");
    try {
        work();
        run("COMMIT");
    } catch (...) {
        if (!sqlite3_get_autocommit(db.get())) sqlite3_exec(db.get(), "ROLLBACK", nullptr, nullptr, nullptr);
        throw;
    }
}

void Database::function(const char* name, void (*f)(sqlite3_context*, int, sqlite3_value**)) {
    sqlite3_create_function_v2(db.get(), name, 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC, nullptr, f, nullptr, nullptr, nullptr);
}
