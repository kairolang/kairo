#pragma once

inline int cells[4] = {1, 2, 3, 4};
[[gnu::const]] inline const int &at(int i) { return cells[i]; }
[[gnu::pure]] inline int &place(int i) { return cells[i]; }
inline int cell(int i) { return cells[i]; }
inline void set_cell(int i, int v) { cells[i] = v; }

inline int events = 0;
inline int event() { return ++events; }
inline int event_count() { return events; }
[[gnu::pure]] inline int called(int a = event()) { return a; }
inline thread_local int counted = event();
