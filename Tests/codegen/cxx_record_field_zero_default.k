// A field of an imported C or C++ record type with no initializer is
// zero-initialized as a field of a number type is (variables.mdx, Default
// Initialization), in a constructor that never writes it and in the
// implicit one. A record with a user-provided default constructor runs it.
// The stack is filled with a nonzero pattern by an earlier call first, so a
// field left indeterminate reads that pattern. An aggregate whose member has
// an explicit default constructor is built as `T t;` builds it (no `{}`,
// which C++ rejects for it), alone and in an array.

ffi "c" import "cxx_record_field_zero_default_c.h"
ffi "c++" import "cxx_record_field_zero_default.h"

class HasCtor {
    pub var k:   i32         = 1
    pub var p:   ZPlain
    pub var m:   ZMixed
    pub var w:   ZCtor
    pub var c:   ZC
    pub var ps:  [ZPlain; 2]
    pub var ae:  ZAggEx
    pub var ad:  ZAggDM
    pub var aes: [ZAggEx; 2]
    fn HasCtor(self, v: i32) {
        self.k = v
    }
}

struct NoCtor {
    pub var p:  ZPlain
    pub var m:  ZMixed
    pub var c:  ZC
    pub var ae: ZAggEx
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

fn plain_zero(p: ZPlain) -> bool {
    return p.a == 0 && p.b == 0 && p.c == 0.0 && p.arr[0] == 0 && p.arr[3] == 0 && p.p == &null
}

fn c_zero(c: ZC) -> bool {
    return c.x == 0 && c.y == 0 && c.name[0] == 0 && c.name[7] == 0
}

fn probe_ctor() -> i32 {
    var h   = HasCtor(3)
    var bad = 0
    if !plain_zero(h.p) {
        bad += 1
    }

    if h.m.a != 7 || h.m.b != 0 {
        bad += 2
    }

    if h.w.v != 42 {
        bad += 4
    }

    if !c_zero(h.c) {
        bad += 8
    }

    if !plain_zero(h.ps[0]) || !plain_zero(h.ps[1]) {
        bad += 16
    }

    if h.ae.e.q != 5 || h.ad.d.n != 0 || h.aes[0].e.q != 5 || h.aes[1].e.q != 5 {
        bad += 512
    }

    return bad
}

fn probe_implicit() -> i32 {
    var n   = NoCtor()
    var bad = 0
    if !plain_zero(n.p) {
        bad += 32
    }

    if n.m.a != 7 || n.m.b != 0 {
        bad += 64
    }

    if !c_zero(n.c) {
        bad += 128
    }

    if n.ae.e.q != 5 {
        bad += 1024
    }

    return bad
}

fn main() -> i32 {
    var bad = 0
    dirty()
    bad += probe_ctor()
    dirty()
    bad += probe_implicit()
    // One HasCtor built: its ZCtor field's constructor ran once.
    if zctor_runs != 1 {
        bad += 256
    }

    return if bad == 0 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
