#pragma once

// An aggregate with a member whose default constructor is explicit: `T t;`
// builds it, `T t = {};` and `T t{}` (aggregate initialization, which
// copy-list-initializes the member) are ill-formed.
struct XEx {
    explicit XEx() {}
    int q = 5;
};

struct XAggEx {
    XEx e;
    int x;
};

inline int xctor_runs = 0;

// A user-provided explicit default constructor runs, and only it.
struct XCtor {
    explicit XCtor() : v(42) { ++xctor_runs; }
    int v;
};
