#pragma once

// private and public fields: no standard layout
class Odd {
    int a;

public:
    int b;
    int c;
};

template <class T> struct Own {
    T a;

private:
    int p;

public:
    T b;

    static int off() { return (int)__builtin_offsetof(Own, b); }
};
