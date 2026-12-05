// Two source roots remapped to one prefix (--remap-path-prefix a=/src and
// b=/src) give inputs/panic_remap_roots/a/m.k and b/m.k one file name,
// /src/m.k. Their panics sit at the same byte offset, on different lines
// and columns. Each file is its own TU, so the site ids are made apart;
// they must still differ, or a panic's what() lists the other file's
// location beside its own. The host (host.cc) panics through b/m.k, then
// a/m.k, and each names only its own line and column.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -Xkairo --emit-headers=%t.d/h -Xkairo --remap-path-prefix=%S/inputs/panic_remap_roots/a=/src -Xkairo --remap-path-prefix=%S/inputs/panic_remap_roots/b=/src %S/inputs/panic_remap_roots/entry.k %S/inputs/panic_remap_roots/host.cc -I %t.d/h -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      b 2 what: i32 at /src/m.k:3:16
// CHECK-NEXT: a 1 what: i32 at /src/m.k:2:53
// CHECK-EMPTY:
