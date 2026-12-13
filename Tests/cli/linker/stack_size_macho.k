// A Mach-O link passes no -stack_size by default: the 8 MiB stack is raised
// at start-up, and -stack_size would make every later setrlimit of the
// stack limit fail. --stack-size passes it, in hex.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-arm64-macosx
// RUN: %kairo %s --target=arm64-apple-macosx14.0 --print-ld-args | %FileCheck %s --check-prefix=NONE
// NONE-NOT: -stack_size
// RUN: %kairo %s --target=arm64-apple-macosx14.0 --print-ld-args --stack-size=2M | %FileCheck %s --check-prefix=SET
// SET: -stack_size 0x200000
