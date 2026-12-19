// A range of a local vector read inside its block, copied out as a vector,
// and a range of the caller's vector returned to it.

fn sum(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    var s        = v[0..2]
    return s[0] + s[1]
}

fn copied_out(a: i32) -> [i32] {
    var v: [i32] = [a, a + 1]
    return v[0..2].to_vec()
}

fn lent(const v: [i32]) -> [const i32;] {
    return v[1..]
}

fn main() -> i32 {
    var w: [i32] = [5, 6, 7]
    var c        = copied_out(10)
    return sum(1) + c[1] + lent(w)[0]
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 20
