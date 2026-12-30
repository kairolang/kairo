#pragma once
#include <cstdio>

#include <source_location>

inline int here(int line = __builtin_LINE()) { return line; }

inline void by_line(int line = __builtin_LINE()) { std::printf("line %d\n", line); }

inline void by_location(int n, std::source_location at = std::source_location::current()) {
    std::printf("call %d at %u\n", n, at.line());
}

// the default argument of a default argument is the place of the outer call
inline void by_other(int line = here()) { std::printf("other %d\n", line); }

inline void by_column(int column = __builtin_COLUMN()) { std::printf("column %d\n", column); }

inline void by_file(const char *file = __builtin_FILE()) { std::printf("file %s\n", file); }

template <class T> void by_template(T n, int line = __builtin_LINE()) {
    std::printf("template %d at %d\n", int(n), line);
}

// no place of the caller: a function's name is in its text, and a call written
// in this header has a line of this header
inline void by_function(const char *name = __builtin_FUNCTION()) { std::printf("in %s\n", name); }

inline int in_header() { return here(); }

// Its default constructor asks for the place of whoever builds it, which for a
// member is the constructor of the class around it
struct Stamp {
    int line;
    Stamp(int l = __builtin_LINE()) : line(l) {}
};
