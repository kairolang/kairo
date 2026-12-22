// A driver option that is an alias of a clang-cl one stays in the user's
// spelling: the plain driver does not take /winsysroot and would read it as a
// file name.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --print-from-clang -- -Xmicrosoft-windows-sys-root dir a.c | %FileCheck %s
// CHECK: clang-only: -Xmicrosoft-windows-sys-root dir{{$}}
