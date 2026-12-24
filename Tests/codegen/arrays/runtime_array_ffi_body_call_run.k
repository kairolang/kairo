// A call of an `ffi "c"` function inside its own body checks the arguments of
// that call: an extent that reads an earlier array reads the argument, not the
// array the body itself was given.

import std::io

@no_inline
fn len(n: usize) -> usize {
    return n
}

ffi "c" fn same(n: usize, const a: [i32; n], const b: [i32; a.size()], k: i32) -> i32 {
    if k == 0 {
        return a[0] * 10 + b[n - 1]
    }

    return same(n, a, b, k - 1) + 1
}

ffi "c" fn shorter(n: usize, const a: [i32; n], const b: [i32; a.size()], k: i32) -> i32 {
    if k == 0 {
        return a.size() as i32 * 10 + b[n - 1]
    }

    var c = [7, 8]
    return shorter(2, c, c, 0) * 100 + b[2]
}

fn main() -> i32 {
    var a = [1, 2, 3]
    io::println(f"same {same(len(3), a, a, 2)}")
    io::println(f"shorter {shorter(3, a, a, 1)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      same 15
// CHECK-NEXT: shorter 2803
