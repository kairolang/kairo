#pragma once
struct Bits {
    int a : 12;
    Bits() : a(1) {}
};
struct Holder {
    Bits inn;
};
