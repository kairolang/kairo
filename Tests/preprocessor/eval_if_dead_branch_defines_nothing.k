// A `macro` in an `eval if` branch the preprocessor decides false defines
// nothing: only the taken branch's definition exists. So a branch and its
// `else` may each define the same macro, and a fallback under
// `!defined!(NAME)` gives way to a -D NAME. A dead branch inside a function
// body leaves the body free to define the name itself.

import std::io::println

macro ON! { 1 }

eval if defined!(ON) {
    macro PICK! { 7 }
} else {
    macro PICK! { 1 }
}

eval if !defined!(ON) {
    macro LATE! { 1 }
} else if defined!(ON) {
    macro LATE! { 20 }
} else {
    macro LATE! { 300 }
}

// Without -D SIZE, in a file with no ffi import, SIZE is defined only if
// the target predefines it: the branch is taken, so SIZE! is 64. With
// -D SIZE=128 the branch is dead.
eval if !defined!(SIZE) {
    macro SIZE! { 64 }
}

fn body() -> i32 {
    eval if !defined!(ON) {
        macro arm! { 1 }
    }

    macro arm! { 2 }
    return arm!
}

fn main() -> i32 {
    println(f"{PICK!} {LATE!} {SIZE!} {body()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: { %kairo %s --type-check-only -D SIZE=128 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.e %t.exe %t2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 7 20 64 2
// RUN: %kairo %s -D SIZE=128 -o %t2.exe --cache-dir %t.e
// RUN: %t2.exe | %FileCheck %s --check-prefix=SIZED
// SIZED: 7 20 128 2
