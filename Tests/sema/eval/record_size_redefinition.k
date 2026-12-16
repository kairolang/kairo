// Two overloads that differ only in how they write a plain record's size are
// one function: the size is its number.
struct P {
    pub var a: i32
    pub var b: i32
}

fn same(const a: [u8; 8]) -> i32 {
    return 1
}

// CHECK: record_size_redefinition.k:[[@LINE+1]]:1: error [R029E]: redefinition of 'same'
fn same(const a: [u8; sizeof P]) -> i32 {
    return 2
}

fn other(const a: [u8; 4]) -> i32 {
    return 3
}

fn other(const a: [u8; sizeof P]) -> i32 {
    return 4
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
