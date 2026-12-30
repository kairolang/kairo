// A CI run splits the tests by the time each took in the last whole run: a
// target gets shards in proportion to its time, all targets together no more
// than GitHub runs at once, macOS apart. The times are in the form of lit's own
// file, "seconds name", and a test that did not run has none

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 -B %S/inputs/ci_split_by_time.py %S/../../.. %t | %FileCheck %s
// CHECK: {{^}}144000.00 a/long.k
// CHECK-NEXT: {{^}}0.50 a/short.k
// CHECK-NEXT: whole: {'linux-x64': 18, 'win-x64': 36, 'mac-arm64': 5} jobs at once: 60
// CHECK-NEXT: one short test: {'linux-x64': 1, 'win-x64': 1, 'mac-arm64': 1}
// CHECK-NEXT: a new test counts as the mean: True
