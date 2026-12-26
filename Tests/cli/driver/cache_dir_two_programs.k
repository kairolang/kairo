// Runs that share one --cache-dir compile side by side, and each links the
// objects it wrote: two programs with a module of one name keep their own.
// The objects are kept under the names a single run gives them.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: python3 %S/inputs/cache_dir_two_programs/run.py --rounds 5 --dir %t.d -- %kairo | %FileCheck %s
// CHECK: round 4: ok
// RUN: rm -rf %t.d
