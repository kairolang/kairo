// A float literal beside a const f256 / f512 operand takes the operand's
// type, const included; it is still built as the class from its encoding.

fn main() -> i32 {
    const a: f256 = 1.5
    var b = a * 3.0
    const c: f512 = 0.5
    var d = 2.0 + c
    return ((b as f64) + (d as f64)) as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 7
