// Two named imports that bring different macros under one name are R016E at
// the second import, with an R016N note at the first. A use of the name is
// no extra error.

import na::{m!}
// CHECK: macro_named_collision.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: macro 'm!' is brought by two named imports
import nb::{m!}
// CHECK-NEXT: macro_named_collision.k:5:{{[0-9]+}}: note [R016N]: 'm!' is first imported here

fn main() -> i32 {
    return m!()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs/macro_named_collision --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %S/inputs/macro_named_collision/same.k -I %S/inputs/macro_named_collision -o %t.exe
// RUN: %t.exe
