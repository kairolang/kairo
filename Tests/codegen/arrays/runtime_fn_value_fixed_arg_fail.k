// A fixed array of another length than the parameter needs stops the program
// at the callee's entry when the call goes through a `fn` value, whose type
// does not say which argument is the length.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK-NOT: got
// CHECK: argument has length 3, but parameter 'a' needs length 4

import std::io

fn main() -> i32 {
    var v: [i64; 3] = [1, 2, 3]
    var f = fn (n: usize, const a: [i64; n]) -> i64 {
        return a[0]
    }

    io::eprintln(f"got {f(4, v)}")
    return 0
}
