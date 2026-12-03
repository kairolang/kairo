#pragma once

struct Proxy {
    int tag;
};

struct IntCmp {
    int v;
    int operator==(const IntCmp& o) const { return v == o.v ? 7 : 0; }
    int operator<(const IntCmp& o) const { return v < o.v ? 9 : 0; }
};

struct PEq {
    int v;
    Proxy operator==(const PEq& o) const { return Proxy{v == o.v ? 3 : 4}; }
    Proxy operator<(const PEq& o) const { return Proxy{v < o.v ? 5 : 6}; }
};
