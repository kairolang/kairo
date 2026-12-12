// --freestanding finds a target's sysroot as any build does: a root built on
// first use serves it as a bundled one would, so --print-dirs names the same
// root with and without the flag.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-mips-linux-musl
// RUN: %kairo %s --target=mips-linux-musl --print-dirs | sed -n 's/^sysroot: *\([^ ]*\).*/\1/p' > %t.hosted
// RUN: %kairo %s --target=mips-linux-musl --freestanding --print-dirs | sed -n 's/^sysroot: *\([^ ]*\).*/\1/p' > %t.free
// RUN: diff %t.hosted %t.free
// RUN: %FileCheck %s < %t.free
// CHECK: {{.+}}/{{.+}}
// CHECK-NOT: {{^/$}}
