// A tuple's == is evaluated at compile time where every element compares by
// its builtin ==, nested tuples included.

eval TOP = (3, 'k') == (3, 'k')

fn main() -> i32 {
    eval SAME = (1, 'a', true) == (1, 'a', true)
    eval DIFF = (1, (2u8, 3.5)) != (1, (2u8, 4.5))
    eval assert SAME && DIFF && TOP
    eval assert (1, 2) != (2, 1)
    return if (SAME && DIFF && TOP) => (0) else => 1
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
