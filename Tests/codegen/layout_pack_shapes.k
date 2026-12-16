// `@pack(N)` on a generic record, a class with a base and a class with a
// virtual method lays it out as `#pragma pack(N)` does: the header the
// compiler writes is compiled beside a C++ twin of every record under the
// pragma, and the sizes, the alignments and the field offsets are compared
// (layout_pack_shapes_windows.k: on the Microsoft ABI).

import std::io::println

@pack(2) pub struct <T> Gen { pub var a: u8; pub var b: T; pub var c: u8; pub var d: u64 }
@pack(4) pub struct <T, U> Two { pub var a: u8; pub var b: T; pub var c: U }
@pack(8) pub union <T> Un { pub var a: u8; pub var b: T }

pub class Small { pub var x: u16 = 1; pub var y: u8 = 2 }
pub class Mid { pub var m: u32 = 1; pub var n: u8 = 2 }
@pack(2) pub class Derived derives Small { pub var a: u8 = 3; pub var d: u64 = 4; pub var e: u32 = 5 }
@pack(4) pub class Both derives Small, Mid { pub var a: u8 = 3; pub var d: u64 = 4 }
@pack(2) pub class More derives Derived { pub var f: u8 = 3; pub var g: u64 = 4 }

@pack(4) pub class Virt { pub var a: u8 = 1; pub var d: u64 = 2; pub var s: u16 = 3; pub virtual fn get(const self) -> u64 { return self.d } }
@pack(2) pub class VirtBase derives Small { pub var a: u8 = 1; pub var d: u64 = 2; pub var s: u16 = 3; pub var e: u8 = 4; pub virtual fn get(const self) -> u64 { return self.d } }
@pack(8) pub class Sub derives Poly { pub var a: u8 = 1; pub var d: u64 = 2; pub override fn get(const self) -> u64 { return self.d } }
pub class Poly { pub var p: u8 = 1; pub virtual fn get(const self) -> u64 { return 0 } }
@pack(2) @align(16) pub class Wide { pub var a: u8 = 1; pub var d: u64 = 2; pub virtual fn get(const self) -> u64 { return self.d } }
@pack(2) pub class <T> GenVirt { pub var a: u8; pub var b: T; pub var c: u8; pub fn GenVirt(self, a: u8, b: T, c: u8) { self.a = a; self.b = b; self.c = c } pub virtual fn get(const self) -> u8 { return self.a } }

// A C++ caller reads the instances through this header.
pub fn touch(g: Gen<u32>, t: Two<u16, u64>) -> u8 { return g.a }

// An ADT over an instance: its size is the one the instance has.
enum <T> Opt { Some { v: T }, None }

fn at(base: unsafe *u8, p: unsafe *u8) -> usize { return (p as usize) - (base as usize) }

fn main() -> i32 {
    var        g   = Gen<u32> { a: 1, b: 70000, c: 3, d: 1 << 40 }
    var unsafe *pg = unsafe (unsafe &g as unsafe *u8)
    g.b += 5
    g.d += 1
    println(f"Gen<u32> {sizeof Gen<u32>} {alignof Gen<u32>} b={at(pg, unsafe (unsafe &g.b as unsafe *u8))} d={at(pg, unsafe (unsafe &g.d as unsafe *u8))} {g.a} {g.b} {g.c} {g.d}")

    var h = Gen { a: 1u8, b: 7u8, c: 3u8, d: 9u64 } // inferred: T is u8, under the cap
    println(f"Gen<u8> {sizeof Gen<u8>} {alignof Gen<u8>} {h.b} {h.d}")
    println(f"Opt {sizeof Opt<Gen<u32>>}")

    var        m   = More()
    var unsafe *pm = unsafe (unsafe &m as unsafe *u8)
    m.d += 10
    println(f"More {alignof More} {at(pm, unsafe (unsafe &m.d as unsafe *u8)) % 2} {m.x} {m.y} {m.a} {m.d} {m.e} {m.f} {m.g}")

    var        v   = Virt()
    var unsafe *pv = unsafe (unsafe &v as unsafe *u8)
    v.d = 77
    println(f"Virt {sizeof Virt} {alignof Virt} d={at(pv, unsafe (unsafe &v.d as unsafe *u8))} {v.a} {v.get()} {v.s}")

    var w = VirtBase()
    w.d = 78
    println(f"VirtBase {alignof VirtBase} {w.x} {w.y} {w.a} {w.get()} {w.s} {w.e}")

    var s         = Sub()
    var p: *Poly = &s
    println(f"Sub {alignof Sub} {p->get()}")
    println(f"Wide {alignof Wide} {Wide().get()}")

    var gv = GenVirt<u64>(4, 5, 6)
    println(f"GenVirt {sizeof GenVirt<u64>} {alignof GenVirt<u64>} {gv.get()} {gv.b} {gv.c}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --target x86_64-linux-musl --emit-headers %t.d/l/h
// RUN: %clangxx --target=x86_64-linux-musl -std=c++23 -fsyntax-only -Wno-invalid-offsetof -I %t.d/l -I %S/../../Lib %S/inputs/layout_pack_shapes.cc
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/c
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: Gen<u32> 16 2 b=2 d=8 1 70005 3 1099511627777
// CHECK-NEXT: Gen<u8> 12 2 7 9
// CHECK-NEXT: Opt 18
// CHECK-NEXT: More 2 0 1 2 3 14 5 3 4
// CHECK-NEXT: Virt 24 4 d=12 1 77 3
// CHECK-NEXT: VirtBase 2 1 2 1 78 3 4
// CHECK-NEXT: Sub 8 2
// CHECK-NEXT: Wide 16 2
// CHECK-NEXT: GenVirt 20 2 4 5 6
