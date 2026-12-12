// XFAIL: *
// Waiting on: a nullable is not Eq (SC162E "'i32?' does not conform to 'Eq'")
// though `n == m` on two `i32?` compiles, and an `extend` cannot name `T?`
// for a bare `T` (SC284E). When it XPASSes, delete the XFAIL line.

fn main() -> i32 {
    var v: [i32?] = [1, null]
    var n: i32? = null
    var two: i32? = 2
    if !(n in v) || two in v {
        return 10
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
