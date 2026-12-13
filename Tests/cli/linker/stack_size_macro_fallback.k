// A library's own fallback for __KAIRO_STACK_SIZE__ stays unused: the driver's
// value is defined, so `defined!` is true and the use reads that value; a -D
// of it wins over the driver's.
import std::io

eval if !defined!(__KAIRO_STACK_SIZE__) {
    macro __KAIRO_STACK_SIZE__! { 1048576 }
}

pub eval STACK_SIZE: usize = __KAIRO_STACK_SIZE__!

fn main() -> i32 {
    std::io::print(f"stack {STACK_SIZE}\n")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, host-x86_64, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target x86_64-linux-musl -o %t.d/def --cache-dir %t.d/c
// RUN: %t.d/def | %FileCheck %s --check-prefix=DEF
// DEF: stack 8388608
// RUN: %kairo %s --target x86_64-linux-musl --stack-size=3M -o %t.d/set --cache-dir %t.d/c
// RUN: %t.d/set | %FileCheck %s --check-prefix=SET
// SET: stack 3145728
// RUN: %kairo %s --target x86_64-linux-musl -D__KAIRO_STACK_SIZE__=12345 -o %t.d/user --cache-dir %t.d/c
// RUN: %t.d/user | %FileCheck %s --check-prefix=USER
// USER: stack 12345
