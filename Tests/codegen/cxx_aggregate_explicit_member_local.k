// Every declaration of an imported C++ aggregate whose member's default
// constructor is explicit, written with no initializer, is
// value-initialized: a local, an array local, a global, a file-scope and a
// function-local `thread`, a function-local `static`, a class field, a
// static and a `thread` class field, and a local a split constructor's
// second half reads (variables.mdx, Default Initialization): the member's
// own constructor runs and the other members read 0. A record with a user-provided explicit default constructor runs
// it. The stack is filled with a nonzero pattern first, so a member left
// indeterminate reads that pattern.

ffi "c++" import "cxx_aggregate_explicit_member_local.h"

var    g:  XAggEx
thread tg: XAggEx

class Holder {
    pub var    k:  i32         = 1
    pub var    a:  XAggEx
    pub var    ar: [XAggEx; 2]
    pub var    c:  XCtor
    pub static s:  XAggEx
    pub static sa: [XAggEx; 2]
    pub thread ts: XAggEx
    fn Holder(self, v: i32) {
        self.k = v
    }
}

fn dirty() -> i64 {
    var buf: [i64; 512]
    var i               = 0
    while i < 512 {
        buf[i] = 0x5a5a5a5a5a5a5a5a
        i += 1
    }

    var s: i64 = 0
    i = 0
    while i < 512 {
        s += buf[i]
        i += 1
    }

    return s
}

fn built(a: XAggEx) -> bool {
    return a.e.q == 5 && a.x == 0
}

fn probe_locals() -> i32 {
    var a:  XAggEx
    var ar: [XAggEx; 3]
    var nn: [[XAggEx; 2]; 2]
    var c:  XCtor
    var bad                  = 0
    if !built(a) {
        bad += 1
    }

    if !built(ar[0]) || !built(ar[2]) {
        bad += 2
    }

    if !built(nn[0][0]) || !built(nn[1][1]) {
        bad += 4
    }

    if c.v != 42 {
        bad += 8
    }

    return bad
}

fn probe_field() -> i32 {
    var h   = Holder(3)
    var bad = 0
    if !built(h.a) || !built(h.ar[0]) || !built(h.ar[1]) {
        bad += 16
    }

    if h.c.v != 42 {
        bad += 32
    }

    return bad
}

fn probe_statics() -> i32 {
    static ls: XAggEx
    thread lt: XAggEx
    var    bad        = 0
    if !built(tg) || !built(ls) || !built(lt) {
        bad += 256
    }

    if !built(Holder::s) || !built(Holder::sa[0]) || !built(Holder::sa[1]) || !built(Holder::ts) {
        bad += 512
    }

    return bad
}

// The const field splits the constructor; `n` is declared before the split
// and read after it, so it lives in a slot.
class Split {
    pub const k:  i32
    pub var   ok: bool = false
    fn Split(self, v: i32) {
        var n: XAggEx
        self.k  = v
        self.ok = built(n)
    }
}

fn main() -> i32 {
    var bad = 0
    if !built(g) {
        bad += 64
    }

    dirty()
    bad += probe_locals()
    dirty()
    bad += probe_field()
    bad += probe_statics()
    dirty()
    if !Split(7).ok {
        bad += 1024
    }

    // One local XCtor and one Holder field: two constructor runs.
    if xctor_runs != 2 {
        bad += 128
    }

    return bad
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BACKEND --allow-empty
// BACKEND-NOT: CL001E
// RUN: %t.exe
