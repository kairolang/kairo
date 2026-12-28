#pragma once

inline int events = 0;
inline int event() { return ++events; }

inline thread_local int at_file = event();
struct OfThread {
    static inline thread_local int member = event();
};
