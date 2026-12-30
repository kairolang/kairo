// `try_c_str` still answers and warns with the names that replace it.

import std::io

fn main() -> i32 {
    var s: string = "ab"
    if s.try_c_str() != null {
        io::println("OK")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %t.exe | %FileCheck %s
// WARN: warning [SC146W]: 'try_c_str' is deprecated: use c_str, or c_ptr for a literal
// CHECK: OK
