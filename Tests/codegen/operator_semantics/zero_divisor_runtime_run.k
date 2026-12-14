// OperatorSemantics: a divisor that is 0 only when the program runs (a
// local, not a constant) compiles, and the division crashes as before:
// the runtime's message and the crash exit.

fn main() -> i32 {
    var z: i32 = 0
    var a: i32 = 10
    return a / z
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe 2> %t.err; test $? -eq 134
// RUN: grep -q 'kairo: division by zero' %t.err
