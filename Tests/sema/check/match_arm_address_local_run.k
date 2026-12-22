// A `match` expression whose arms are addresses of locals, read inside their
// block, and one whose arms are the caller's pointers, returned.

enum E {
    A,
    B,
}

fn pick(e: E) -> i32 {
    var a  = 1
    var b  = 2
    var *p = match e { case E::A => &a  case E::B => &b }
    return *p
}

fn either(e: E, p: *i32, q: *i32) -> *i32 {
    return match e { case E::A => p  case E::B => q }
}

fn main() -> i32 {
    var x = 10
    var y = 20
    return pick(E::A) + pick(E::B) + *either(E::B, &x, &y)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 23
