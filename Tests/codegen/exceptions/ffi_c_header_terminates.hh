// A header's C functions with no exception specification, defined in Kairo.
#pragma once
#include "guard.hh"

extern "C" int c_bare(int x);
namespace lib {
extern "C" int c_ns(int x);
}
