#pragma once
struct Shape {
    [[gnu::pure]] virtual int area() const { return 1; }
    virtual ~Shape() = default;
};
struct Square : Shape {
    [[gnu::pure]] int area() const override { return 4; }
};
