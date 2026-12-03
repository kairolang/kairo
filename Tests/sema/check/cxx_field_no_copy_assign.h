#pragma once
#include <mutex>

// A const member deletes the implicit copy and move assignment.
struct ConstAgg {
    const int c;
};

// Copyable and assignable.
struct Plain {
    int v;
};

// No default constructor, and no copy (the mutex).
struct NoDefLock {
    NoDefLock(int v) : c(v) {}
    int c;
    std::mutex m;
};

// Assignable from a derived class only.
struct ProtAssign {
    int v = 0;

protected:
    ProtAssign& operator=(const ProtAssign&) = default;
};
