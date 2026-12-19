// `>=` and `>>=` in an expression stay comparison and shift assignment: only
// a list read as a type is closed by them.
//
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=S118W
// RUN: %t.exe

fn main() -> i32 {
    var a: i32 = 4
    var b: i32 = 2
    var c: i32 = 1
    var n: i32 = 0
    if a < b && c >= 1 {
        n = 1
    }

    var s: u32 = 64
    s >>= 2
    if a > b && c >= 1 {
        n += 2
    }

    if n != 2 || s != 16 {
        return 1
    }

    return 0
}
