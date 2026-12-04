// Two module files in one directory whose names differ only by case are one
// file on a case-insensitive volume and two elsewhere, so the import is
// P002E. Needs a volume that keeps both: on default macOS and Windows the
// second write replaces the first and there is nothing to report.

// REQUIRES: case-sensitive-fs
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'pub fn a() -> i32 { return 1 }' > %t.d/Mod.k
// RUN: echo 'pub fn b() -> i32 { return 2 }' > %t.d/mod.k
// RUN: echo 'import Mod::a' > %t.d/main.k
// RUN: echo 'fn main() -> i32 { return a() }' >> %t.d/main.k
// RUN: cd %t.d && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: error [P002E]: 'Mod' and 'mod' in '{{.*}}' differ only by case
