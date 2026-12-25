#pragma once

inline int own_runs = 0;

inline int take_own_runs() {
    int n = own_runs;
    own_runs = 0;
    return n;
}

struct Own {
    int v = 0;

    Own *operator&() {
        ++own_runs;
        return this;
    }

    const Own *operator&() const {
        ++own_runs;
        return this;
    }

    int operator&(int mask) const;
};

inline int Own::operator&(int mask) const {
    return v & mask;
}
