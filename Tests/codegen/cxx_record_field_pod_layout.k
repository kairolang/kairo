// A class whose fields are plain C structs and that has no user-provided
// constructor stays POD for layout: zeroing those fields must not give them
// a default member initializer, which would make its default constructor
// non-trivial. A derived class then starts after the base's full size
// (no tail padding reuse), and `@packed` packs it as a member
// (attributes-builtin.mdx). A class with a constructor that has a body is
// not POD either way: its derived class reuses the tail padding and a packed
// record keeps its alignment. The fields still read 0 wherever the class is
// built without an initializer (variables.mdx, Default Initialization): a
// local, an array element, a field of a class whose constructor does not
// write it. The stack is filled with a nonzero pattern by an earlier call
// first, so a field left indeterminate reads that pattern.

ffi "c" import "cxx_record_field_pod_layout.h"

import std::io

class P2 {
    pub var p: LPLong
    pub var q: LPChar
}

class DP2 derives P2 {
    pub var c: u8
}

class P3 {
    pub var p: LPLong
    pub var q: LPChar
    fn P3(self) { }
}

class DP3 derives P3 {
    pub var c: u8
}

class P4 {
    pub var p: LPLong
    pub var q: LPChar
    fn P4(self) = default
}

class DP4 derives P4 {
    pub var c: u8
}

@packed
struct PK2 {
    var a: u8
    var s: P2
}

@packed
struct PK3 {
    var a: u8
    var s: P3
}

class Holder {
    pub var k:  i32     = 1
    pub var s2: P2
    pub var s4: P4
    pub var a2: [P2; 2]
    pub var d2: DP2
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

fn z2(s: P2) -> bool {
    return s.p.a == 0 && s.q.c == 0
}

fn z4(s: P4) -> bool {
    return s.p.a == 0 && s.q.c == 0
}

fn probe_locals() -> i32 {
    var a:  P2
    var b:  P4
    var d:  DP2
    var bad     = 0
    if !z2(a) || !z4(b) {
        bad += 1
    }

    if d.p.a != 0 || d.q.c != 0 || d.c != 0 {
        bad += 2
    }

    return bad
}

fn probe_arrays() -> i32 {
    var a: [P2; 3]
    var b: [P4; 3]
    return if z2(a[0]) && z2(a[2]) && z4(b[1]) => 0 else => 4
}

fn probe_field() -> i32 {
    var h   = Holder(3)
    var bad = 0
    if !z2(h.s2) || !z4(h.s4) {
        bad += 8
    }

    if !z2(h.a2[0]) || !z2(h.a2[1]) {
        bad += 16
    }

    if h.d2.p.a != 0 || h.d2.q.c != 0 || h.d2.c != 0 {
        bad += 32
    }

    return bad
}

fn main() -> i32 {
    io::println(f"DP2 {sizeof DP2} {alignof DP2}")
    io::println(f"DP4 {sizeof DP4} {alignof DP4}")
    io::println(f"PK2 {sizeof PK2} {alignof PK2}")
    io::println(f"DP3 {sizeof DP3} {alignof DP3}")
    io::println(f"PK3 {sizeof PK3} {alignof PK3}")
    var bad = 0
    dirty()
    bad += probe_locals()
    dirty()
    bad += probe_arrays()
    dirty()
    bad += probe_field()
    io::println(f"zero {bad}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A SC518 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// sizes by data model: `long` is 8 bytes on LP64, 4 on Windows (LLP64). PK3 also
// by platform: a @packed record packs its non-POD member on Darwin, as clang lays it out
// RUN: %t.exe | %FileCheck %s --check-prefixes=CHECK,%if host-windows %{LLP64,COFF%} %else %{LP64%} %if host-linux %{--check-prefix=ELF%} %if host-darwin %{--check-prefix=MACHO%}

// LP64: DP2 24 8
// LLP64: DP2 12 4
// LP64-NEXT: DP4 24 8
// LLP64-NEXT: DP4 12 4
// LP64-NEXT: PK2 17 1
// LLP64-NEXT: PK2 9 1
// LP64-NEXT: DP3 16 8
// LLP64-NEXT: DP3 8 4
// ELF-NEXT: PK3 24 8
// MACHO-NEXT: PK3 17 1
// COFF-NEXT: PK3 12 4
// CHECK-NEXT: zero 0
