#pragma once

struct Quiet {
    virtual int get() noexcept { return 1; }
    virtual ~Quiet() = default;
};

inline int read_quiet(Quiet& q) { return q.get(); }
