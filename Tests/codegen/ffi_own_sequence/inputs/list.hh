#pragma once

// A list written with ',': 'free_list' takes any left operand by a function of
// its namespace, 'member_list' by a member. No Kairo program below writes a ','
inline int list_runs = 0;

inline int take_list_runs() {
    int n     = list_runs;
    list_runs = 0;
    return n;
}

namespace free_list {
struct Item {
    int v;
    Item(int x) : v(x) {}
    Item(const Item &o) : v(o.v) {}
    ~Item() {}
    int  value() const { return v; }
};

inline Item make(int x) { return Item(x); }

template <class L>
Item operator,(L &&, const Item &) {
    ++list_runs;
    return Item(0);
}
} // namespace free_list

namespace member_list {
struct Item {
    int v;
    Item(int x) : v(x) {}
    Item(const Item &o) : v(o.v) {}
    ~Item() {}
    int  value() const { return v; }

    template <class R>
    Item operator,(R &&) const {
        ++list_runs;
        return Item(0);
    }
};

inline Item make(int x) { return Item(x); }
} // namespace member_list
