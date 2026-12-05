// A private declaration is another file's and is never visible here, so
// one that a wildcard import reaches does not take part in this file's
// lookup: two of them under one name do not collide, and beside a public
// one of another module the name means the public one. pa also declares a
// private name the builtin library declares privately.

import std::io
import pa::*
import pb::*
import pc::*

fn main() -> i32 {
    var p = Pair { v: 1000 }
    io::println(f"{pa_get()} {pb_get()} {digit_pairs[0]} {p.v}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs -o %t.exe 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.exe | %FileCheck %s
// DIAG-NOT: error [
// CHECK: 15 106 7 1000
