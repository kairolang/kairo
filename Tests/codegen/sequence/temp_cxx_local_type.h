#pragma once

// Types a body returns and no other body can name.

inline auto make_local(int n) {
    struct L {
        int v;

        explicit L(int n) : v(n) {}
        L(const L &) = default;
        ~L() { v = -100; }

        int num() const { return v; }
    };

    return L(n);
}

inline auto make_nested(int n) {
    struct L {
        struct M {
            int v;

            explicit M(int n) : v(n) {}
            M(const M &) = default;
            ~M() { v = -100; }

            int num() const { return v; }
        };
    };

    return typename L::M(n);
}

inline auto make_unnamed(int n) {
    struct {
        int v;

        int num() const { return v; }
    } x{n};

    return x;
}

template <class T> struct Box {
    T t;

    explicit Box(T x) : t(x) {}
    Box(const Box &) = default;
    ~Box() {}

    int num() const { return t.num(); }
};

inline auto make_box(int n) {
    return Box<decltype(make_local(1))>(make_local(n));
}

inline auto make_box_of_nested(int n) {
    return Box<decltype(make_nested(1))>(make_nested(n));
}

inline auto make_box_of_unnamed(int n) {
    return Box<decltype(make_unnamed(1))>(make_unnamed(n));
}

// Its name is written with its key.
inline auto make_keyed(int n) {
    struct L {
        int v;

        ~L() { v = -100; }

        int num() const { return v; }
    };

    struct L x{n};
    return x;
}

template <auto M> struct Reads {
    int v;

    ~Reads() { v = -100; }

    int num() const { return v; }
};

// An instance over a member of the class.
inline auto make_reads(int n) {
    struct L {
        int v;
    };

    return Reads<&L::v>{n};
}

template <class T> struct Outer {
    struct Inner {
        T t;

        ~Inner() {}

        int num() const { return t.num(); }
    };
};

// A class nested in an instance.
inline auto make_inner(int n) {
    return typename Outer<decltype(make_local(1))>::Inner{make_local(n)};
}

inline auto make_closure(int n) {
    return [n] { return n; };
}

template <class T> int num_of(const T &t) { return t.num(); }
template <class F> int called(const F &f) { return f(); }

inline int same(int n) { return n; }
