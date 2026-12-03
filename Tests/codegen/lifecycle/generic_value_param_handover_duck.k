// A `<T: type>` body that passes a `T` it built to a generic function's
// by-value `x: T`: the call names the callee's arguments (C++ cannot
// deduce a parameter that is the caller's object at a destructive
// instance), and each object is destroyed once.
import std::io::println

class M {
    pub var v: i32
    pub fn M(self, v: i32) { self.v = v }
    @move
    pub fn M(self, other: Self) = default
    fn op finally(self) { println(f"dtor {self.v}") }
}

fn <T> g(x: T) { var y = x }

fn <T: type> temp(v: i32) { g(T(v)) }

fn main() -> i32 {
    temp<M>(1)
    println("-- again")
    temp<M>(2)
    println("-- end")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      dtor 1
// CHECK-NEXT: -- again
// CHECK-NEXT: dtor 2
// CHECK-NEXT: -- end
