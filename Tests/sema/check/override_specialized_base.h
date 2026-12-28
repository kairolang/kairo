#pragma once
// `Snk`: the primary's `put` returns another type than the specializations'.
template <class T> struct Snk {
    virtual int put(T) { return 1; }
    virtual T get(T x) { return x; }
    virtual ~Snk() = default;
};
template <> struct Snk<double> {
    virtual float put(double) { return 2; }
    virtual ~Snk() = default;
};
template <class T> struct Snk<T*> {
    virtual float put(T*) { return 3; }
    virtual T* get(T* x) { return x; }
    virtual ~Snk() = default;
};
inline float put_double(Snk<double>* p) { return p->put(1.0); }
inline float put_pointer(Snk<int*>* p) { return p->put(nullptr); }

// `Fin`: the primary's `put` is final, the specializations' is not.
template <class T> struct Fin {
    virtual int put(T) final { return 1; }
    virtual ~Fin() = default;
};
template <> struct Fin<double> {
    virtual int put(double) { return 2; }
    virtual ~Fin() = default;
};
template <class T> struct Fin<T*> {
    virtual int put(T*) { return 3; }
    virtual ~Fin() = default;
};
inline int fin_double(Fin<double>* p) { return p->put(1.0); }
inline int fin_pointer(Fin<int*>* p) { return p->put(nullptr); }

// `Small`: which body serves an instance is for `enable_if` to say.
template <bool B> struct When {};
template <> struct When<true> { using type = void; };
template <class T, class U = void> struct Small {
    virtual int put(T) { return 1; }
    virtual ~Small() = default;
};
template <class T> struct Small<T, typename When<(sizeof(T) < 4)>::type> {
    virtual float put(T) { return 2; }
    virtual ~Small() = default;
};
inline float put_small(Small<short>* p) { return p->put(1); }

// `Three` derives a specialization over a value.
template <int N> struct Count {
    virtual int put(int) final { return N; }
    virtual ~Count() = default;
};
template <> struct Count<3> {
    virtual float put(int) { return 3; }
    virtual ~Count() = default;
};
struct Three : Count<3> {};
inline float put_three(Three* p) { return p->put(1); }
