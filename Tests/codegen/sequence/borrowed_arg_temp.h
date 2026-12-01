#pragma once
// An owner that counts the live ones, and views that keep its address.
inline int &live_owners() {
    static int n = 0;
    return n;
}

struct Owner {
    int v;
    Owner(int x) : v(x) { ++live_owners(); }
    Owner(const Owner &o) : v(o.v) { ++live_owners(); }
    ~Owner() { --live_owners(); }
};

struct View {
    const void *at;
};

inline View view(const Owner &o) { return View{&o}; }

template <class S>
inline View look(const S &s) {
    return View{&s};
}

// How many owners are alive while the call runs.
inline int alive(View, int) { return live_owners(); }
