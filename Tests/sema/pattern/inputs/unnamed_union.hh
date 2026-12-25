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
