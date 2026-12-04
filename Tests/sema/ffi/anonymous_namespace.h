#pragma once

namespace {
struct A {
    int a;
};
inline int fa() { return 3; }
const int CA = 7;
}

namespace lib {
namespace {
struct B {
    int b;
};
inline int fb() { return 4; }
const int CB = 9;
}

inline namespace v1 {
namespace {
struct C {
    int c;
};
}
}
}
