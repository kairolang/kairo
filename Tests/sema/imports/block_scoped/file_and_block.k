// The same import at file scope and in a function: both see it, and neither
// collides with the other.

import std::io

fn f() {
    import std::io
    io::println("in f")
}

fn main() -> i32 {
    f()
    io::println("in main")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}} [
// RUN: %t.exe | %FileCheck %s
// CHECK: in f
// CHECK-NEXT: in main
