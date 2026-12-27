// How the C++ parts talk with Swift: their texts, and their exceptions.
#pragma once
#import <Foundation/Foundation.h>

#include <exception>
#include <string>

inline NSString *text(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }
inline std::string plain(NSString *s) { return s ? s.UTF8String : ""; }

/// Does the work; a C++ exception becomes an NSError and nil.
template <class Work> auto attempt(NSError **error, Work work) -> decltype(work()) {
    try {
        return work();
    } catch (const std::exception &e) {
        if (error) *error = [NSError errorWithDomain:@"Core" code:1 userInfo:@{NSLocalizedDescriptionKey: text(e.what())}];
        return {};
    }
}
