// The mistake is in a function of the imported module, which nothing calls: it
// is reported in that module, by the check alone and by a build

import self::shown

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { %kairo %s -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="nternal"
// RUN: not %kairo %s -o %t.d/a.exe
// RUN: test ! -e %t.d/a.exe
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="nternal"
// RUN: not %kairo %s --type-check-only
// CHECK: shown.k:5:17: error [SC001E]: this expression does not type-check
