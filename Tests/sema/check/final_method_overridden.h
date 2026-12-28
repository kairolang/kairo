#pragma once
struct CxxBase {
    virtual ~CxxBase() = default;
    virtual int open() { return 1; }
    virtual int shut() final { return 2; }
};
struct CxxMid : CxxBase {
    int open() final { return 3; }
};
template <class T> struct CxxSlot {
    virtual ~CxxSlot() = default;
    virtual int put(T) final { return 1; }
    virtual int take(T) { return 1; }
};
template <> struct CxxSlot<double> {
    virtual ~CxxSlot() = default;
    virtual int put(double) { return 2; }
    virtual int take(double) final { return 2; }
};
template <class T> struct CxxSlot<T*> {
    virtual ~CxxSlot() = default;
    virtual int put(T*) { return 3; }
    virtual int take(T*) final { return 3; }
};
