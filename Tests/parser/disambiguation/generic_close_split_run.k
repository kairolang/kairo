// A `>=` or `>>=` that closes a generic list in a type is read as the closing
// `>` and the `=` after it, with a warning that asks for the space. The type
// is the same as the spaced spelling, written and inferred.
//
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: %t.exe

struct <T> Box {
    var v: T
}

fn <T> wrap(v: T) -> Box<T> {
    return Box<T>{ v: v }
}

fn main() -> i32 {
    // CHECK: [[@LINE+1]]:{{[0-9]+}}: warning [S118W]
    var a: Box<i32>= Box<i32>{ v: 7 }
    // CHECK: [[@LINE+1]]:{{[0-9]+}}: warning [S118W]
    var b: Box<Box<i32>>= Box<Box<i32>>{ v: Box<i32>{ v: 8 } }
    var d = wrap(a)
    var e: Box<Box<i32>> = wrap(wrap(1))

    if a.v != 7 || b.v.v != 8 || d.v.v != 7 || e.v.v != 1 {
        return 1
    }

    return 0
}
