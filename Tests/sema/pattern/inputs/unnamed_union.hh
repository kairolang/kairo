#pragma once

struct Two {
    int x;
    int y;
};

struct Rec {
    int tag;
    union {
        Two       pair;
        long long raw;
    };
    union {
        int       small;
        long long large;
    };
};

struct Pack {
    union {
        struct {
            Two pair;
            int beside;
        };
        long long raw;
    };
};

union Halves {
    Two       half;
    long long bits;
};

struct Nest {
    union {
        struct {
            union {
                Two       deep;
                long long over;
            };
            Two      next;
            Halves   named;
            unsigned low : 3;
        };
        Two whole;
    };
};

union Top {
    struct {
        Two first;
        Two second;
    };
    Two both;
};

struct Left {
    union {
        Two       left;
        long long left_raw;
    };
};

struct Right {
    union {
        Two       right;
        long long right_raw;
    };
};

struct Derived : Left, Right {
    int own;
};

template <typename T>
struct Cell {
    int tag;
    union {
        T         value;
        long long raw;
    };
};
