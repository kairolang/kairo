import wide::*

class F512 {
    var v: i32 = 5
}

fn main() -> i32 {
    var a = F256::seven()
    var b: F512 = F512()
    return a.v + b.v
}

// --- lit wiring -----------------------------------------------------------
// A program's own F256 (here imported) and F512 (declared in the file) are
// the classes it means: the builtin classes, imported implicitly because
// the names appear, do not shadow them or collide with them.
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/wide_float_own && { %kairo %s -I . -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %t.exe; test $? -eq 12
