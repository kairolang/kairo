// guard-hoist (Optimize/GuardHoist.k) under -g. Both arms of sub's `if`
// open with the bounds check of `[u32; 8]`, the read `b->w[i]` in one arm
// and the store `a->w[i]` in the other, on the same index and length, so
// above -O0 the check is tested once, ahead of the `if`. With -g the
// inlined check's lexical blocks are debug info the verifier rejects
// before any Kairo pass runs; the pass must neither blame itself for them
// nor rewrite differently: -g and no -g keep one failure call in sub.
//
// The run: a = [5, 0, 9] minus b = [7, 1] with borrow, 32-bit words.

import std::io

class Words {
    pub var w: [u32; 8]
    pub var n: usize
}

@no_inline
fn sub(a: *Words, b: *const Words) {
    var borrow: u64 = 0
    for var i: usize = 0; i < a->n; ++i {
        var bw: u64 = if i < b->n => b->w[i] else => 0u64
        var t       = (a->w[i] as u64) - bw - borrow
        a->w[i] = t as u32
        borrow  = (t >> 32) & 1
    }
}

fn main() -> i32 {
    var a = Words()
    var b = Words()
    a.n    = 3
    b.n    = 2
    a.w[0] = 5
    a.w[2] = 9
    b.w[0] = 7
    b.w[1] = 1
    sub(&a, const &b)
    io::println(f"{a.w[0]} {a.w[1]} {a.w[2]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -g -O2 -c -o %t.d/g.o --cache-dir %t.d/cg
// RUN: %kairo %s -g -O2 --emit=llvm-ir --cache-dir %t.d/irg
// RUN: %kairo %s -O2 --emit=llvm-ir --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=HOIST < %t.d/irg/guard_hoist_debug_info.ll
// RUN: %FileCheck %s --check-prefix=HOIST < %t.d/ir/guard_hoist_debug_info.ll
// RUN: rm -f %t.d/run.exe
// RUN: %kairo %s -g -O2 -o %t.d/run.exe --cache-dir %t.d/cg
// RUN: %t.d/run.exe | %FileCheck %s --check-prefix=OUT

// HOIST-LABEL: define {{.*}}@_ZN22guard_hoist_debug_info3subE
// size_t mangles as m (LP64) or y (LLP64): the failure call is _Z15__kairo_ix_fail<size_t>b<size_t>.
// HOIST:       call void @_Z15__kairo_ix_fail{{[a-z]b[a-z]}}(
// HOIST-NOT:   call void @_Z15__kairo_ix_fail{{[a-z]b[a-z]}}(
// HOIST:       {{^}}}

// OUT: 4294967294 4294967294 8
