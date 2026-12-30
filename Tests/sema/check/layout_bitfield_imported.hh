#pragma once
struct Flags {
    int a : 12;
    int plain;
    Flags() : a(1), plain(2) {}
};
struct Outer {
    Flags inn;
};
