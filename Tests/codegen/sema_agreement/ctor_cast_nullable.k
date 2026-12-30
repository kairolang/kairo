// `x as W?` through a constructor of W makes the W and wraps it, so the one
// constructor call is W's and clang resolves it to the declaration Sema chose,
// from a value and from a `T?`.

class Sq {
    pub var n: i32 = 4
}

class W {
    pub var a: i32

    pub fn W(self, const s: Sq) {
        self.a = s.n
    }
}

fn maybe(some: bool) -> Sq? {
    if some {
        return Sq()
    }

    return null
}

fn main() -> i32 {
    var a? = Sq() as W?
    var b? = maybe(true) as W?
    var c? = maybe(false) as W?
    if a == null || b == null || c != null {
        return 1
    }

    return a.a + b.a - 8
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: %t.exe
// CHECK-NOT: I012W
