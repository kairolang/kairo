// A record that carries a vector and a view of it keeps both: the vector's
// buffer moves along with the vector, so the view is good after the return.

struct Both {
    var v:    [i32]
    var part: [const i32;]
}

fn carried() -> Both {
    var   v: [i32] = [5, 6]
    const s        = v[0..1]
    return Both { v: v, part: s }
}

fn main() -> i32 {
    var b = carried()
    return b.part[0] + b.v[1]
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 11
