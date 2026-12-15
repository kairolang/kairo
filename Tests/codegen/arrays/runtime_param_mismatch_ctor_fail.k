// A constructor that builds a field from a runtime-array parameter (a
// `const` field, so ahead of the body) checks the argument's length before
// it reads the array.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK-NOT: built
// CHECK: argument has length 3, but parameter 'a' needs length 4

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

class Rec {
    const k: i64
    var   z: i64

    fn Rec(self, n: usize, const a: [i64; n]) {
        self.k = a[0]
        self.z = self.k + 1
    }
}

fn main() -> i32 {
    var w: [i64; len_of(3)]
    var r                   = Rec(len_of(4), w)
    io::eprintln(f"built {r.z}")
    return 0
}
