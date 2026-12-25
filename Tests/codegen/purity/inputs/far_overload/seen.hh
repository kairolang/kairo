#pragma once

struct Z {
    int v;
};

[[gnu::pure]] inline int named(const Z &a) { return a.v; }
[[gnu::pure]] inline int plain(const Z &a) { return a.v; }
[[gnu::pure]] inline int operator-(const Z &a) { return a.v; }
[[gnu::pure]] inline int operator*(const Z &a, const Z &b) { return a.v; }
extern "C" [[gnu::pure]] inline int c_named(int x, ...) { return x; }
