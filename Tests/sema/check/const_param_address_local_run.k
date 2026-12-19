// The address of a `const` scalar parameter read inside the function, or
// its value copied out, and the address of a `const` record parameter
// returned to the caller, which owns that record.

struct S {
    var n: i32 = 1
}

fn read_local(const n: i32) -> i32 {
    var *p = &n
    return *p + 1
}

fn copied_out(const n: i32) -> i32 {
    var *p = &n
    var k  = *p
    return k
}

fn record_field(const s: S) -> *const i32 {
    return const &s.n
}

fn main() -> i32 {
    var s  = S { n: 40 }
    var *r = record_field(s)
    return read_local(1) + copied_out(10) + *r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 52
