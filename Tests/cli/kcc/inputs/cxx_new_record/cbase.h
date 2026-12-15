// cbase.h: C++ types. CBase is the base of a Kairo class; Gadget is C++'s
// alone, so its blocks stay on C++'s heap whoever news them.
#pragma once
struct CBase { int t = 3; };
struct Gadget { int v; Gadget() : v(1) {} explicit Gadget(int x) : v(x) {} };
