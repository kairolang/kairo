// `push_str` still appends and warns with the name that replaces it.

import std::io

fn main() -> i32 {
    var s: string = "a"
    s.push_str("b")
    s.push_string("c")
    if s == "abc" {
        io::println("OK")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %t.exe | %FileCheck %s
// WARN: warning [SC146W]: 'push_str' is deprecated: use push_string
// CHECK: OK
