#pragma once
struct shape {
    struct Bad {
        int n;
    };
};

inline shape::Bad make_bad(int n) { return shape::Bad{n}; }
