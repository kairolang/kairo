// A literal past the largest int is a `long` to C++, and on Darwin an i64 is a
// `long long`: the overload that takes a `long` is the exact one there too, and
// Sema and the backend agree on it.

// REQUIRES: sysroot-arm64-macosx
// RUN: { %kairo %s --target=arm64-apple-macosx11.0 -fsema-agreement --print-ir 2>&1 || true; } | %FileCheck %s --implicit-check-not=I012W --implicit-check-not='{{error \[}}'

ffi "c++" import "./large_literal_overload_darwin.hh"

// CHECK: ::beside_template(3000000000)
fn t() -> i32 {
    return beside_template(3000000000)
}

fn l() -> i32 {
    return beside_long_long(3000000000)
}

fn main() -> i32 {
    return 0
}
