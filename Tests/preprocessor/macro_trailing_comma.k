// A comma after a macro call's last argument ends the list; it adds no empty
// argument, for a user macro and a value builtin alike. An argument that
// expands to nothing still counts: count!(1, rest!(5)) is 2.

macro add!(a, b) { a + b }

fn main() -> i32 {
    var x = add!(1, 2,)
    var y = add!(
        3,
        4,
    )
    var n = count!(1, 2,)
    var m = count!(1, rest!(5),)
    var k = count!(1, rest!(5))
    if x != 3 || y != 7 || n != 2 || m != 2 || k != 2 {
        return 1
    }

    return 0
}

// DIAG-NOT: error

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
