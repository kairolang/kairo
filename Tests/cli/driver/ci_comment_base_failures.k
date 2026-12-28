// The CI comment of a pull request lists apart the tests that failed on the branch it goes to. A test
// that fails there on one target and here on another as well stays a new failure, and the gate fails
// for either kind

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t/res
// RUN: python3 %S/inputs/ci_comment_base_failures.py %t
// RUN: not python3 %S/../../../Scripts/ci/gate.py %t/res --base-failed %t/base.txt --failed %t/failed.txt | %FileCheck %s
// RUN: %FileCheck %s --check-prefix=LIST --input-file=%t/failed.txt
// CHECK: 3 tests failed, 1 of them on `release/9.9.x` too
// CHECK: New failures
// CHECK: <code>a/new.k</code>: Linux x64
// CHECK: <code>a/wider.k</code>: Linux x64, Windows x64
// CHECK: last run of `release/9.9.x`](https://example.invalid/run) too:
// CHECK-NEXT: - `a/old.k`: Linux x64
// LIST: a/new.k{{[[:space:]]}}linux-x64
// LIST: a/old.k{{[[:space:]]}}linux-x64
// LIST: a/wider.k{{[[:space:]]}}linux-x64,win-x64
