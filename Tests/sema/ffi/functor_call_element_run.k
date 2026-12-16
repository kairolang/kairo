// A function object that is an element of a list, or a field of one, is the
// receiver of its `op ()` as a method's is: a mutable list gives a mutable
// object (the overload that counts), a const one a const object (1000 more).
// Reading it as const in both cases called the const overload on a mutable
// element, with no diagnostic.

ffi "c++" import "cxx_functor_call.h"

class Adder {
    pub var n: i32 = 0

    pub fn op () (self, x: i32) -> i32 {
        self.n += x
        return self.n
    }
}

class Row {
    pub var cs: [Counter]
}

fn twice(x: i32) -> i32 = x * 2

fn main() -> i32 {
    var v: [Counter] = [Counter()]
    v[0](5)
    std::println(f"{v[0](2)}") // 7
    (v[0])(1)
    std::println(f"{(v[0])(1)}") // 9
    var s = v[0]("x")            // -1: only a const overload takes it
    std::println(f"{s}")

    const k: [Counter] = [Counter()]
    std::println(f"{k[0](2)}") // 1002

    var h: [Holder] = [Holder()]
    h[0].c(5)
    std::println(f"{h[0].c(2)}") // 7

    var m: [[Counter]] = [[Counter()]]
    m[0][0](5)
    std::println(f"{m[0][0](2)}") // 7

    var r = Row()
    r.cs.push(Counter())
    r.cs[0](5)
    std::println(f"{r.cs[0](2)}") // 7

    var a: [Adder] = [Adder()]
    a[0](3)
    std::println(f"{a[0](4)}") // 7

    const f: [fn(i32) -> i32] = [twice]
    std::println(f"{f[0](21)}") // 42
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      {{^}}7{{$}}
// CHECK-NEXT: {{^}}9{{$}}
// CHECK-NEXT: {{^}}-1{{$}}
// CHECK-NEXT: {{^}}1002{{$}}
// CHECK-NEXT: {{^}}7{{$}}
// CHECK-NEXT: {{^}}7{{$}}
// CHECK-NEXT: {{^}}7{{$}}
// CHECK-NEXT: {{^}}7{{$}}
// CHECK-NEXT: {{^}}42{{$}}
