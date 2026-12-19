// A byte string bound to a [const u8;] picks the constructor of the
// Slice<const T> specialization: the agreement pass has no finding, and the
// program sees the bytes.

fn first(const s: [const u8;]) -> u8 {
    return s[0]
}

fn main() -> i32 {
    const a: [const u8;] = b"AB"
    return (first(a) as i32) + (first(b"C") as i32) + (a.size() as i32) - 65 - 67 - 2
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty --check-prefix=QUIET
// QUIET-NOT: I012W
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
