// Writing JSON; simdjson only reads it.
#pragma once
#include <cstdio>
#include <string>
#include <string_view>

inline void quote(std::string& out, std::string_view text) {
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

inline std::string asJson(std::string_view text) {
    std::string out;
    quote(out, text);
    return out;
}
