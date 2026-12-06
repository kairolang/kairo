// --incremental-sema asks for records and --no-cache for none: both on the
// command line is a warning, the records are not kept and the compile still
// succeeds. The environment form alone drops the records without a word.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env -u KAIRO_NO_CACHE %kairo %s --no-cache --incremental-sema --cache-dir %t.d/c1 -o %t.d/p1 2>&1 | %FileCheck %s --check-prefix=FLAG
// RUN: test -z "$(find %t.d/c1 -type d -name mod 2>/dev/null)"
// RUN: env KAIRO_NO_CACHE=1 %kairo %s --incremental-sema --cache-dir %t.d/c2 -o %t.d/p2 2>&1 | %FileCheck %s --check-prefix=ENV --allow-empty
// RUN: test -z "$(find %t.d/c2 -type d -name mod 2>/dev/null)"
// FLAG: warning [U001W]: --incremental-sema ignored: --no-cache bypasses every persistent cache
// ENV-NOT: ignored
