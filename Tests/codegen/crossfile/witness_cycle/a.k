// An enum with payloads declared in one file of an import cycle and used
// in `x in c` in both: its witness bodies are built by a file that sees the
// row once the enum is laid out, whichever file of the cycle lowers first.

import b::*

pub fn base() -> i32 {
    return 0
}

fn main() -> i32 {
    var v: [P] = [P::A { v: 1 }]
    if !(P::A { v: 2 } in v) || P::B in v || has_b(v) {
        return 10
    }

    var s: {P} = {P::B}
    if !(P::B in s) || P::A { v: 1 } in s {
        return 11
    }

    return pick() - 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d/s && cp %S/a.k %S/inputs/b.k %t.d/s/
// RUN: cd %t.d/s && %kairo -I %t.d/s a.k -o %t.d/a.exe --cache-dir %t.d/c
// RUN: %t.d/a.exe
