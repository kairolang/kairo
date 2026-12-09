// --no-oslib takes the os modules out of a build for x86 with no OS, not the
// C library stand-in the builtin library compiles against there, nor the os
// layer's runtime: a program that uses the builtin library still links,
// with or without an --os-dir beside the flag.

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    return v[1]
}

// CHECK-NOT: error

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.a %t.b %t.c
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-oslib --no-syslib --no-stdlib -o %t.a 2>&1 | %FileCheck %s --allow-empty
// RUN: test -f %t.a
// RUN: %kairo %s --target=i686-unknown-none-elf --no-oslib --no-syslib --no-stdlib -o %t.b 2>&1 | %FileCheck %s --allow-empty
// RUN: test -f %t.b
// RUN: %kairo_bin %s --target=x86_64-unknown-none-elf --no-oslib --no-syslib --no-stdlib -o %t.c 2>&1 | %FileCheck %s --allow-empty
// RUN: test -f %t.c
