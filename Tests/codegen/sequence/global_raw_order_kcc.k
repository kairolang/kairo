// A C++ file that includes this one reads and writes a global built in
// place through its declaration, a reference to the record: the object is
// whole, built as written, before the host's `main`, and what the host
// writes the Kairo side reads.

pub class Pin {
    pub var v: i32 = 0
    pub fn Pin(self) { }
    pub fn Pin(self, v: i32) { self.v = v }
    @copy pub fn Pin(self, const other: Self) = delete
    @move pub fn Pin(self, other: Self) = delete
}

// Declared v, p; written p, v below.
pub struct PinS { pub var v: i32; pub var p: Pin }

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return d
}

pub var later = PinS { p: Pin(step(1)), v: step(2) }

pub fn order() -> i32 {
    return seq
}

pub fn later_v() -> i32 {
    return later.v
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: printf '#include "%s"\nstatic_assert(__is_same(decltype(global_raw_order_kcc::later), global_raw_order_kcc::PinS &), "");\nint main() {\n  if (global_raw_order_kcc::order() != 12) return 1;\n  if (global_raw_order_kcc::later.v != 2 || global_raw_order_kcc::later.p.v != 1) return 2;\n  global_raw_order_kcc::later.v = 7;\n  return global_raw_order_kcc::later_v() == 7 ? 0 : 3;\n}\n' > %t.d/host.cc
// RUN: %kcc -std=c++23 -O0 -c %t.d/host.cc -o %t.d/host.o
// RUN: %kcc -O0 -c %s -o %t.d/lib.o
// RUN: %kcc %t.d/host.o %t.d/lib.o -o %t.d/app
// RUN: %t.d/app
// RUN: %kcc -std=c++23 -O2 -c %t.d/host.cc -o %t.d/host2.o
// RUN: %kcc -O2 -c %s -o %t.d/lib2.o
// RUN: %kcc %t.d/host2.o %t.d/lib2.o -o %t.d/app2
// RUN: %t.d/app2
