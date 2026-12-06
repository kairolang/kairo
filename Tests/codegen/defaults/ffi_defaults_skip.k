// A named argument may skip a C++ default clang folds to a constant: `b`'s
// default 2 is passed in its slot, `c` is given.
ffi "c++" import "defs.hh"

fn main() -> i32 {
    return span3(1, c: 9) - 100
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 29
