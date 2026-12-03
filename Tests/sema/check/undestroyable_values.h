#pragma once

// A deleted destructor.
struct DelDtor {
    DelDtor() = default;
    ~DelDtor() = delete;
    int x = 0;
};

// A private destructor.
class PrivDtor {
    ~PrivDtor() {}

public:
    PrivDtor() = default;
    int x = 0;
};

// A protected destructor: a derived class may destroy it, nothing else.
class ProtDtor {
protected:
    ~ProtDtor() {}

public:
    ProtDtor() = default;
    int x = 0;
};
