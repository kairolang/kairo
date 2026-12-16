// A panic raised under `@file` and `@line` names the reported place in its
// what(), read from the panic site table at run time.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -Xkairo --emit-headers=%t.d/h %S/inputs/panic_line_mark/m.k %S/inputs/panic_line_mark/host.cc -I %S/inputs/panic_line_mark -I %t.d/h -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK: m 1 what: i32 at gen/m.in:61:16
