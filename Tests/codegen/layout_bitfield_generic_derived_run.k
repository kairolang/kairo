// `@fieldwidth(N)` in a generic record, a class with a base and a class with a
// virtual method: the size, the alignment and the offset of the plain field
// after the bit-fields are the ones the target's C++ ABI gives (Itanium here),
// and the stores truncate to the field's width.

import std::io::println

struct <T> Gen {
    @fieldwidth(3) var a: u32
    @fieldwidth(7) var c: u32
    var              b: u8
    var              p: *T?
}

class Base { pub var x: u8 = 1 }

class Derived derives Base {
    @fieldwidth(3) pub var a: u32 = 2
    pub var              b: u8  = 3
}

class Virt {
    @fieldwidth(3) pub var a: u32 = 4
    pub var              b: u8  = 5

    pub virtual fn get(const self) -> u32 {
        return self.a
    }
}

// An ADT over an instance with bit-fields.
enum <T> Opt { Some { v: T }, None }

fn at(base: unsafe *u8, p: unsafe *u8) -> usize {
    return (p as usize) - (base as usize)
}

fn main() -> i32 {
    var        g   = Gen<u8> { a: 1, c: 2, b: 3, p: null }
    var unsafe *pg = unsafe (unsafe &g as unsafe *u8)
    println(
        f"Gen<u8> {sizeof Gen<u8>} {alignof Gen<u8>} b={at(pg, unsafe &g.b)}",
    )

    var        w   = Gen<u64> { a: 1, c: 2, b: 3, p: null }
    var unsafe *pw = unsafe (unsafe &w as unsafe *u8)
    println(
        f"Gen<u64> {sizeof Gen<u64>} {alignof Gen<u64>} b={at(pw, unsafe (unsafe &w.b as unsafe *u8))}",
    )

    var        d   = Derived()
    var unsafe *pd = unsafe (unsafe &d as unsafe *u8)
    println(
        f"Derived {sizeof Derived} {alignof Derived} b={at(pd, unsafe &d.b)}",
    )

    var        v   = Virt()
    var unsafe *pv = unsafe (unsafe &v as unsafe *u8)
    println(f"Virt {sizeof Virt} {alignof Virt} b={at(pv, unsafe &v.b)}")

    println(f"Opt {sizeof Opt<Gen<u8>>}")

    g.a = 7
    g.a += 2
    g.c = 100
    w.b = 200
    d.a += 7
    v.a = 6
    println(
        f"values {g.a} {g.c} {g.b} {w.a} {w.c} {w.b} {d.x} {d.a} {d.b} {v.get()} {v.b}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, !host-windows
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: Gen<u8> 16 8 b=2
// CHECK-NEXT: Gen<u64> 16 8 b=2
// CHECK-NEXT: Derived 4 4 b=2
// CHECK-NEXT: Virt 16 8 b=9
// CHECK-NEXT: Opt 24
// CHECK-NEXT: values 1 100 3 1 2 200 1 1 3 6 5

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-DAG: unsigned int a{{ ?}}: 3
// CXX-DAG: unsigned int c{{ ?}}: 7
