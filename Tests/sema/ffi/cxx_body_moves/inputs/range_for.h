#pragma once

// StringMap's shape: a range-for over a non-dependent base's range inside a
// member of a class template with a dependent base, and a member of the
// element type so the object is a MOVE value when V is a Kairo class.
struct BagImpl {
    void **table = nullptr;
    unsigned nb = 0;
    unsigned items = 0;

    struct Span {
        void **b;
        void **e;
        void **begin() const { return b; }
        void **end() const { return e; }
    };

    Span buckets() { return Span{table, table + nb}; }
    bool empty() const { return items == 0; }
};

template <class A> struct AllocHolder {
    A alloc;
};

template <class V, class A = int> struct Bag : BagImpl, private AllocHolder<A> {
    V first;

    struct Entry {
        V val;
        void destroy() { val.~V(); }
    };

    void clear() {
        if (empty()) return;
        for (void *&b : buckets()) {
            if (b) {
                static_cast<Entry *>(b)->destroy();
            }
            b = nullptr;
        }
        items = 0;
    }
};
