#pragma once
struct Shape {
    virtual int area() const { return 1; }
    virtual ~Shape() = default;
};
