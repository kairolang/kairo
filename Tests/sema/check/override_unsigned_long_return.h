#pragma once
// A return written with the integer type of C, of a class and of a template.
struct Meter {
    virtual unsigned long count(double) { return 1; }
    virtual ~Meter() = default;
};
template <class T> struct MeterOf {
    virtual unsigned long count(T) { return 1; }
    virtual ~MeterOf() = default;
};
inline int ask(Meter* m) { return (int)m->count(1); }
inline int ask_of(MeterOf<double>* m) { return (int)m->count(1); }
