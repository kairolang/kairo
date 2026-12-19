// The share size report reads a curated manifest that has no per-root size and lists roots
// with no input tree (windows-msvc, darwin): only the roots the share tree replaces count.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: python3 %S/inputs/size_report_manifest.py %S/../../../Scripts 2>&1 | %FileCheck %s
// CHECK: roots: x86_64-linux-gnu-glibc2.31,x86_64-linux-musl,x86_64-windows-gnu
// CHECK: total {{.*}}| 3 |
// CHECK: drop the 3 roots
