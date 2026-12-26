// A generic body's f-string hole that prints an address names the
// instance's type, as the concrete hole names it: a record, a list, a
// generic record's instance, a pointer's pointee (a `T` that is a pointer,
// and a `*T`), a pointer to a record, and a generic record's method on its
// field. Each line prints the concrete hole, then the generic one, at the
// same object, so the address matches too. A mutable value still formats
// through a repr whose self is not const.

import std::io::println

class Plain {
    pub var a: i32 = 1
}

class <T> Box {
    pub var v: T

    fn Box(self, v: T) {
        self.v = v
    }

    fn text(self) -> string {
        return f"{self.v}"
    }
}

class Named {
    pub fn repr(const self) -> string = "named"
}

fn <T> one(const x: T) -> string {
    return f"{x}"
}

fn <T> through(p: *T) -> string {
    return f"{p}"
}

fn <T> by_value(x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var p         = Plain()
    var v:  [i32] = [1, 2]
    var b         = Box<i32>(3)
    var n:  i32   = 4
    var *q        = &n
    var *rp       = &p
    var h         = Box<Plain>(Plain())
    var m         = Named()
    println(f"record {p}|{one(p)}")
    println(f"list {v}|{one(v)}")
    println(f"box {b}|{one(b)}")
    println(f"ptr {q}|{one(q)}|{through(q)}")
    println(f"recptr {rp}|{one(rp)}|{through(rp)}")
    println(f"member {h.v}|{h.text()}")
    println(f"repr {m}|{by_value(m)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      record Plain @ [[P:0x[0-9a-f]+]]|Plain @ [[P]]
// CHECK-NEXT: list [i32] @ [[V:0x[0-9a-f]+]]|[i32] @ [[V]]
// CHECK-NEXT: box Box<i32> @ [[B:0x[0-9a-f]+]]|Box<i32> @ [[B]]
// CHECK-NEXT: ptr i32 @ [[Q:0x[0-9a-f]+]]|i32 @ [[Q]]|i32 @ [[Q]]
// CHECK-NEXT: recptr Plain @ [[P]]|Plain @ [[P]]|Plain @ [[P]]
// CHECK-NEXT: member Plain @ [[M:0x[0-9a-f]+]]|Plain @ [[M]]
// CHECK-NEXT: repr named|named
