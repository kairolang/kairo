// A C++ aggregate keeps its default when clang's implicit default
// constructor builds every member (a const member with an initializer
// included): a field of it that a constructor leaves out and a local with
// no initializer are built by it. A field of an aggregate with no default
// is built by the constructor's first whole write (one in each branch
// too), never assigned, and a local of one by a brace initializer.

ffi "c++" import "cxx_aggregate_default.h"

class Holder {
    pub var c: ConstAgg
    pub var b: ConstAgg
    pub var o: OkAgg
    pub var i: ConstInitAgg
    pub var e: NestedOkAgg
    pub var k: i32          = 0
    fn Holder(self, v: i32) {
        self.k = v
        self.c = make_const(v + 1)
        if v > 0 {
            self.b = ConstAgg { c: v }
        } else {
            self.b = ConstAgg { c: -v }
        }
    }
}

fn main() -> i32 {
    var h               = Holder(4)
    var o: OkAgg
    var i: ConstInitAgg
    var e: NestedOkAgg
    var l               = ConstAgg { c: 6 }
    // 4 + 5 + 4 + 2 + 3 + 2 + 2 + 3 + 2 + 6 = 33
    var n = h.k + h.c.c + h.b.c + h.o.b + h.i.c + h.e.inner.b + o.b + i.c + e.inner.b + l.c
    return if (n == 33) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
