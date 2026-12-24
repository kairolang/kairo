#pragma once
struct CxxBase {
    virtual ~CxxBase() = default;
    virtual int open() { return 1; }
    virtual int shut() final { return 2; }
};
struct CxxMid : CxxBase {
    int open() final { return 3; }
};
