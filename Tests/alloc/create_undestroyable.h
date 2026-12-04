#pragma once

// A deleted destructor, built from an argument.
struct DelDtorArg {
    explicit DelDtorArg(int v) : x(v) {}
    ~DelDtorArg() = delete;
    int x;
};

// A private destructor.
class PrivDtorArg {
    ~PrivDtorArg() {}

public:
    explicit PrivDtorArg(int v) : x(v) {}
    int x;
};
