// The record and its specialization are in one file, the braces in a generic body in a
// second, and the instance is made here. The braces give the i64 field of the
// specialization the number of an i64, as in braces on the concrete type: 2147483647 + 2
// is 2147483649.

import Lb::Build::{
    alone,
    build,
}
import std::io::println

fn main() -> i32 {
    for b in [true, false] {
        println(f"sum {alone(2147483647, b).k} {build(true, 2147483647, b).k}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on braces of a generic body that work a number out in the type the field has
// in the instance, and not in the type of the first declaration's field.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      sum 2147483649 2147483649
// OUT-NEXT: sum 2147483650 2147483650
