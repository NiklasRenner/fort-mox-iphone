// What the screens may ask of the two files: read anything, change only what is yours. JSON in, JSON out.
#pragma once
#include "backup.h"

#include <mutex>
#include <string>

class Screens {
public:
    /// Opens files that Catalog has made. `sqlFolder` as for Catalog.
    Screens(const std::string& catalogFile, const std::string& mineFile, const std::string& sqlFolder);

    /// {"sql": ..., "params": {name: value}} -> {"columns": [...], "rows": [[...], ...]}
    std::string query(const std::string& request);
    /// {"id": ..., "steps": [{"sql": ..., "params": {...}}, ...]} -> [{"row": id of the row added, "count": rows changed}, ...]
    /// All steps or none; a request with the same id again answers the same and changes nothing. A value {"step": 0} is the row
    /// that step added.
    std::string change(const std::string& request);

    /// See backup.h. `restore` keeps nothing of what was there; save a copy first.
    void save(const std::string& file);
    void restore(const std::string& file);

private:
    std::mutex reading, writing;
    Database reader, writer;
};
