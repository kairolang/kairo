// `[T]::with_len` still builds the vector and warns with the name that replaces it.

import std::io

fn main() -> i32 {
    var v = [i32]::with_len(3)
    var w = [i32]::with_size(3)
    if v.size() == 3 && w.size() == 3 && v[2] == 0 {
        io::println("OK")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %t.exe | %FileCheck %s
// WARN: warning [SC146W]: 'with_len' is deprecated: use with_size
// CHECK: OK
