#pragma once

struct Bits { int a : 12; int plain; };
inline Bits shared;
struct View { Bits &r; const Bits &cr; Bits v; };
inline View view() { return View{shared, shared, shared}; }
struct Moved { Bits &&r; };
inline Moved moved() { return Moved{static_cast<Bits &&>(shared)}; }
