#pragma once

struct Inner { int d; };
struct Bits {
    int a : 12;
    int plain;
    Inner inner;
    int arr[3];
    Bits() : a(1), plain(7), inner{2}, arr{1, 2, 3} {}
};
inline Bits shared;

struct View { Bits &r; const Bits &cr; Bits v; };
inline View view() { return View{shared, shared, shared}; }
struct Deep { View h; };
inline Deep deep() { return Deep{view()}; }
inline int calls = 0;
inline Deep &counted() { static Deep d = deep(); ++calls; return d; }
struct Moved { Bits &&r; };
inline Moved moved() { return Moved{static_cast<Bits &&>(shared)}; }
