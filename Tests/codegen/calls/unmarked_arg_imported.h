#pragma once

struct CV {
    int v = 1;
};

inline int operator+(const CV &a, const CV &b) { return 1; }

struct Holder {
    CV  cv;
    CV &get() { return cv; }
    CV &operator[](int) { return cv; }
};

struct Bits {
    int lo : 5 = 3;
    int hi : 9 = 77;
};

struct [[gnu::packed]] Packed {
    char tag = 0;
    int  v = 42;
};

struct Target {
    int v = 1;
};

struct Source {
    Target t;
    operator Target &() { return t; }
};
