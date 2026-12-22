// On a hosted target std::io writes through the C library and compiles
// nothing of sys: a sys::handle that cannot be compiled does not stop a
// program that prints.
import std::io::println

fn main() -> i32 {
    println("hi")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.sys && mkdir %t.sys
// RUN: echo 'import sys::not_there' > %t.sys/handle.k
// RUN: %kairo --type-check-only --sys-dir=%t.sys %s 2>&1 | %FileCheck %s --allow-empty
// RUN: %kairo --type-check-only --sys-dir=%t.sys --target=x86_64-windows-gnu %s 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}
