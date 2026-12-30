#pragma once

namespace rivals {
inline int runs = 0;

inline int take_runs() {
    int n = runs;
    runs = 0;
    return n;
}

inline int pick(int) {
    ++runs;
    return 2;
}
} // namespace rivals

namespace inputs::shared_namespace::seen {
inline int pick(int) {
    ++rivals::runs;
    return 2;
}
} // namespace inputs::shared_namespace::seen

namespace inputs::shared_namespace::literal {
inline int pick(int) {
    ++rivals::runs;
    return 2;
}
} // namespace inputs::shared_namespace::literal

namespace inputs::shared_namespace::record {
template <class T> int pick(T &) {
    ++rivals::runs;
    return 2;
}
} // namespace inputs::shared_namespace::record

namespace inputs::shared_namespace {
inline namespace v1 {
namespace versioned {
inline int pick(int) {
    ++rivals::runs;
    return 2;
}
} // namespace versioned
} // namespace v1
} // namespace inputs::shared_namespace

namespace inputs::shared_namespace::brought {
using rivals::pick;
} // namespace inputs::shared_namespace::brought
