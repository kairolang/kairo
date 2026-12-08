// `as` on an element read through the C++ reference `operator[]` / `at` /
// `back` returns: the cast sees the referent (`i64`), not the reference.

ffi "c++" import "vector"
import std::io

fn main() -> i32 {
    var w = cxx::std::vector<i64>()
    w.push_back(7)
    w.push_back(300)
    var a = w[0] as i32
    var b = w.at(1) as i32
    var c = w.back() as f64
    io::println(f"{a} {b} {c}")
    return a + b - 307 + (c as i32) - 300
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 7 300 300
