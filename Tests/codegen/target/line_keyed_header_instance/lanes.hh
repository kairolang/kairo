#pragma once

// A header whose instances depend on the level's macros, as libc++'s
// algorithm vectors do (__native_vector_size follows __AVX__): a compile at
// an AVX level instantiates lanes_first<8> and its lambda, a baseline one
// lanes_first<4>. The lambda's signature passes no vector.

#ifdef __AVX__
#define LANES_WIDTH 8
#else
#define LANES_WIDTH 4
#endif

template <int N>
using lanes_vec = int __attribute__((ext_vector_type(N)));

template <int N>
inline int lanes_first(lanes_vec<N> v) {
    auto set = [&](unsigned char i) { return v[i] != 0; };
    for (int i = 0; i < N; ++i)
        if (set(i))
            return i;
    return N;
}

// Its vtable makes every object of the program emit find, the line file's
// companions included.
struct LanesFinder {
    virtual ~LanesFinder() {}
    virtual int find(const int *p, int x) {
        lanes_vec<LANES_WIDTH> v;
        for (int i = 0; i < LANES_WIDTH; ++i)
            v[i] = p[i] == x;
        return lanes_first<LANES_WIDTH>(v);
    }
};

inline LanesFinder *lanes_finder() {
    static LanesFinder f;
    return &f;
}
