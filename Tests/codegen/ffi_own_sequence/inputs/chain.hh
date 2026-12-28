#pragma once

// 'operator,' of this namespace takes any left operand
namespace chain_list {
inline int runs = 0;

struct Item {
    int v;
    Item(int x) : v(x) {}
    Item(const Item &o) : v(o.v) {}
    ~Item() {}
    int  value() const { return v; }
    Item twin() const { return Item(v + 1); }
};

template <class L>
Item operator,(L &&, const Item &) {
    ++runs;
    return Item(0);
}

template <class T>
struct Holder {
    T        t;
    explicit Holder(int x) : t(x) {}
    T        take() const { return t; }
    T       &ref() { return t; }
    void     set(int x) { t.v = x; }
};

inline int take_runs() {
    int n = runs;
    runs  = 0;
    return n;
}
} // namespace chain_list
