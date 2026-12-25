// A raw `unsafe fn` may unwind: a call through one is one an exception can
// leave, at every optimization level, so a C++ catch arm around it takes what
// a C++ function behind it throws.

ffi "c++" import "raw_fn_unwind.hh"

fn main() -> i32 {
    var f = get_cb()

    try {
        return unsafe f(-1)
    } catch e: cxx::std::invalid_argument {
        return 7
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 -o %t.d/a0 --cache-dir %t.d/c0
// RUN: %t.d/a0; test $? -eq 7
// RUN: %kairo %s -O2 -o %t.d/a2 --cache-dir %t.d/c2
// RUN: %t.d/a2; test $? -eq 7
