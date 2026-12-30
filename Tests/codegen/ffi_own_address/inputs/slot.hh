#pragma once

inline int slot_runs = 0;
inline int seat_runs = 0;

inline int take_slot_runs() {
    int n = slot_runs;
    slot_runs = 0;
    return n;
}

inline int take_seat_runs() {
    int n = seat_runs;
    seat_runs = 0;
    return n;
}

// Owns an int. Its '&' empties it and gives the inner pointer, the way a smart
// pointer to a COM object is handed to a function that fills it
struct Slot {
    int *p = nullptr;

    Slot() = default;
    explicit Slot(int v) : p(new int(v)) {}
    Slot(const Slot &o) : p(o.p ? new int(*o.p) : nullptr) {}
    Slot(Slot &&o) noexcept : p(o.p) { o.p = nullptr; }
    Slot &operator=(Slot o) noexcept {
        int *t = p;
        p = o.p;
        o.p = t;
        return *this;
    }
    ~Slot() { delete p; }

    int value() const { return p ? *p : -1; }

    int **operator&() {
        ++slot_runs;
        delete p;
        p = nullptr;
        return &p;
    }
};

inline Slot make_slot(int v) { return Slot(v); }

// The same with a free '&'
struct Seat {
    int v = -1;

    int value() const { return v; }
};

inline int *operator&(Seat &s) {
    ++seat_runs;
    s.v = -2;
    return nullptr;
}

inline const int *operator&(const Seat &) {
    ++seat_runs;
    return nullptr;
}

inline Seat make_seat(int v) { return Seat{v}; }
