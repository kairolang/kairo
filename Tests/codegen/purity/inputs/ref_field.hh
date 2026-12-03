#pragma once

// A record that holds a reference: a copy of it still refers to the
// original object.
struct Probe {
    int &ref;
    int bias;
};

inline Probe probe_of(int &r) { return Probe{r, 1}; }

// The same for a reference to an array.
struct Span2 {
    int (&arr)[2];
    int bias;
};

inline Span2 span2_of(int (&a)[2]) { return Span2{a, 1}; }

// A record that holds a Probe by value: the reference is one step further in.
struct Nest {
    Probe p;
    int k;
};

inline Nest nest_of(int &r) { return Nest{Probe{r, 1}, 2}; }
