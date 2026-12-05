// What C++ sees of a global built in place: its declaration is a reference
// to the record (`T &x`, `T const &x` for a `const` one), which C++ code
// reads and writes as it would the record. The storage it is bound to and
// the function that builds it are not in the header. A global that needs
// no such build keeps its plain declaration.

pub class Pin {
    pub var v: i32 = 0
    pub fn Pin(self) { }
    pub fn Pin(self, v: i32) { self.v = v }
    @copy pub fn Pin(self, const other: Self) = delete
    @move pub fn Pin(self, other: Self) = delete
}

// Declared v, p; written p, v below except in `plain`.
pub struct PinS { pub var v: i32; pub var p: Pin }

var count: i32 = 0

fn tick(x: i32) -> i32 {
    count += x
    return x
}

pub var later = PinS { p: Pin(tick(2)), v: tick(1) }
pub const FROZEN = PinS { p: Pin(tick(4)), v: tick(3) }
pub var plain = PinS { v: tick(5), p: Pin(tick(6)) }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --input-file=%t.d/h/global_raw_order_header.hh
// RUN: %FileCheck %s --check-prefix=HIDDEN --input-file=%t.d/h/global_raw_order_header.hh
// CHECK-DAG: extern{{.*}}PinS{{ *}}&{{ *}}later;
// CHECK-DAG: extern{{.*}}PinS{{ +}}const{{ *}}&{{ *}}FROZEN;
// CHECK-DAG: extern{{.*}}PinS{{ +}}plain;
// HIDDEN-NOT: __k_gs_
// HIDDEN-NOT: __kairo_ginit_later
// RUN: printf '#include "h/global_raw_order_header.hh"\nint f() { global_raw_order_header::later.v = 7; return global_raw_order_header::later.v + global_raw_order_header::later.p.v + global_raw_order_header::FROZEN.v + global_raw_order_header::plain.v; }\nstatic_assert(__is_same(decltype(global_raw_order_header::later), global_raw_order_header::PinS &), "");\nstatic_assert(__is_same(decltype(global_raw_order_header::FROZEN), const global_raw_order_header::PinS &), "");\n' > %t.d/use.cc
// RUN: %clangxx -std=c++17 -fsyntax-only %t.d/use.cc
