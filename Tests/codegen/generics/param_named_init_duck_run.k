// `T { }` on a `: type` parameter, the regime each instance checks: it is
// typed T and written as `T{}`, which C++ value-initializes per instance
// (an i32 gives 0). It was an internal compiler error in code generation.

fn <T: type> blank() -> T {
    return T{}
}

struct Plain { pub var n: i32 = 7 }

fn main() -> i32 {
    var z = blank<i32>()
    var p = blank<Plain>()
    return z + p.n
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: I011W
// DIAG-NOT: I003E
// DIAG-NOT: error [
// RUN: %t.exe; test $? -eq 7
