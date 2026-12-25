#pragma once
inline int made = 0;
typedef struct { int v = ++made; } Unnamed;
union Either {
    int v;
    float f;
    Either() : v(++made) {}
};
struct Plain {
    int v;
    Plain() : v(++made) {}
};
struct Below : Plain {
    int w;
};
struct Outside {
    struct Inside {
        int v;
        Inside() : v(++made) {}
    };
};
template <class T> struct Of {
    T v;
    Of() : v(++made) {}
    struct Inside {
        T v;
        Inside() : v(++made) {}
    };
};
struct WithUnion {
    union {
        int v = ++made;
        float f;
    };
};
