// A false assertion at file scope of an imported module is a compile error
// at the assertion, with its message. It is never SC234E: an assertion is
// no statement of a script.
import bad

fn main() -> i32 {
    return bad::one() - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: SC234E
// CHECK: bad.k:3:{{[0-9]+}}: error [CL001E]: static assertion failed{{.*}}: i32 is not eight bytes
// CHECK-NOT: SC234E
