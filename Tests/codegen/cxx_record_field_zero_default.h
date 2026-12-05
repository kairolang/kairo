#pragma once

// No constructor and no member initializers: default-initialization
// leaves every field indeterminate, value-initialization zeroes them.
struct ZPlain {
    int a;
    long b;
    double c;
    int arr[4];
    int* p;
};

// A member initializer on one field; the other is still zeroed by
// value-initialization because no default constructor is user-provided.
struct ZMixed {
    int a = 7;
    int b;
};

inline int zctor_runs = 0;

// A user-provided default constructor runs, and only it.
struct ZCtor {
    int v;
    ZCtor() : v(42) { ++zctor_runs; }
};

// An aggregate with a member whose default constructor is explicit, and
// one with a member whose explicit constructor takes a defaulted argument:
// `T t;` builds both, `T t = {};` (and `T t{}`, aggregate initialization)
// is ill-formed, so such a field gets no `{}` and its members' own
// constructors build it.
struct ZEx {
    explicit ZEx() {}
    int q = 5;
};

struct ZAggEx {
    ZEx e;
    int x;
};

struct ZDM {
    explicit ZDM(unsigned n = 0) : n(n) {}
    unsigned n;
};

struct ZAggDM {
    ZDM d;
    int x;
};
