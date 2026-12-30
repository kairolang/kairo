// A header without a guard that one .k file finds beside itself and another by
// name, through -I, is one file: a C++ file that includes both .k files, in either
// order, enters it once.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d/lib && cd %t.d
// RUN: printf 'struct Bare { int a; };\nstatic inline int bare(void) { return 2; }\n' > lib/bare.h
// RUN: printf 'ffi "c" import "bare.h"\n\npub inline fn g() -> i32 { return bare() }\n' > lib/near.k
// RUN: printf 'ffi "c" import "bare.h"\n\npub inline fn p() -> i32 { return bare() }\n' > far.k
// RUN: printf '#include "lib/near.k"\n#include "far.k"\nint main() { return near::g() + far::p() - 4; }\n' > near_far.cpp
// RUN: printf '#include "far.k"\n#include "lib/near.k"\nint main() { return near::g() + far::p() - 4; }\n' > far_near.cpp
// RUN: %kcc -I%t.d/lib near_far.cpp -o near_far.exe && ./near_far.exe
// RUN: %kcc -I%t.d/lib far_near.cpp -o far_near.exe && ./far_near.exe
