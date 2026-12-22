#pragma once

// A header of a library the program does not link: Shape::area is the key
// function of Shape and shape_scale a plain function, and no source of the
// test defines either. Including the header is fine as long as no object
// defines what names them.

int shape_scale(int x);

struct Shape {
    virtual ~Shape() {}
    virtual int area() const;
    int scaled() const { return shape_scale(area()); }
};

template <typename T>
struct Tagged : Shape {
    T tag;
    explicit Tagged(T t) : tag(t) {}
    int both() const { return scaled() + static_cast<int>(tag); }
};

inline int shape_twice(int x) { return shape_scale(x) * 2; }

inline int tagged_area() {
    Tagged<int> t(3);
    return t.both() + shape_twice(4);
}

// Its vtable makes every compile of this header emit blend, whose 256-bit
// argument gives it a copy in the keyed companion.
using shape_lanes = float __attribute__((vector_size(32)));

struct Blender {
    virtual ~Blender() {}
    virtual shape_lanes blend(shape_lanes a) { return a * static_cast<float>(shape_scale(2)); }
};

inline Blender *shape_blender() {
    static Blender b;
    return &b;
}

// What the line file reaches.
inline int linked(int x) { return x * 2; }
