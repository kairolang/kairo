// The positive side of cxx_field_no_copy_assign.k: a constructor's first
// write of a C++ field with no default builds it (no assignment needed, a
// const member is fine), a class holding a mutex is built in place and
// read through a const parameter, and a C++ type with an assignment
// operator is still assigned, and so is a class derived from one whose
// assignment is protected.

ffi "c++" import "<mutex>"
ffi "c++" import "cxx_field_no_copy_assign.h"

class Guarded {
    pub var guard: cxx::std::mutex
    pub var n:     i32             = 0
    fn Guarded(self, n: i32) {
        self.n = n
    }
}

class Pinned {
    pub var a: ConstAgg
    pub var k: i32      = 0
    fn Pinned(self, x: i32) {
        self.a = ConstAgg { c: x }
        self.k = self.a.c + 1
    }
}

// A derived class's `op =` calls the base's protected one.
class Derived derives ProtAssign {
    pub var w: i32 = 0
    fn Derived(self, w: i32) {
        self.w = w
    }
}

fn peek(const g: Guarded) -> i32 {
    return g.n
}

fn main() -> i32 {
    var g = Guarded(4)
    var p = Pinned(5)
    var q = Plain { v: 1 }
    q = Plain { v: 2 }
    var x = Derived(1)
    var y = Derived(3)
    x = y
    // 4 + 5 + 6 + 2 + 3
    if peek(g) + p.a.c + p.k + q.v + x.w == 20 {
        return 0
    }

    return 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
