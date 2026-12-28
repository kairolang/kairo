// Packaging refuses a program that holds a home or mount path of the build machine, and a build
// that ships maps the source trees to fixed names

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && python3 %S/inputs/program_paths.py %S/../../.. %t 2>&1 | %FileCheck %s
// CHECK: programs refused
// CHECK-NEXT: others accepted
// CHECK-NEXT: release builds mapped
// CHECK-NEXT: cargo builds mapped
