#pragma once

struct Held {
    int v;

    explicit Held(int n) : v(n) {}
    Held(const Held &o) : v(o.v) {}
    ~Held() { v = -100; }
};

inline const int *look(const Held &h) { return &h.v; }
inline const int *take(Held &&h) { return &h.v; }

using Look = const int *(*)(const Held &);

struct Table {
    const int *(*look)(const Held &);
    const int *(*take)(Held &&);
};

inline Table table() { return Table{look, take}; }
inline Look getter() { return look; }

inline int read(const int *p, int) { return *p; }
