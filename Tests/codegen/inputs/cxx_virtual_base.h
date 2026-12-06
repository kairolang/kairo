#pragma once

struct CxxVirtualBase {
    virtual ~CxxVirtualBase() = default;
    virtual int area() const = 0;
};

struct CxxPlainBase {
    int n = 0;
};
