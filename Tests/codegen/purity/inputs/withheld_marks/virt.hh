#pragma once

struct Shape {
    [[gnu::pure]] virtual int area() const { return 1; }
    virtual ~Shape() = default;
};

[[gnu::const]] inline int doubled(int x) { return x * 2; }
