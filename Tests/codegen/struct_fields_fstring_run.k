// `f"{v}"` on a struct with no `repr()` and no `op as` to string prints its
// fields as the struct is written, `Name { a: 1, b: "x" }`, in declared
// order, each field as its own hole would print it in its `?` form: a
// string or char quoted and escaped, so no field text passes for the
// struct's own syntax, a struct field as its own fields, a field with a
// `repr()` through it, a `T?` as its value or `null`, a fixed array as its
// elements in brackets. A struct that formats itself keeps its own text. A
// spec pads the whole text as one, as for an address; `?` prints the same
// text. A generic body's hole prints an instance's struct the same way,
// nullable and array fields included. A class still prints its address.

import std::io::*

struct P {
    var x: i32
    var y: i32
}

struct Person {
    var name: string
    var age:  u8
    var at:   P
    var ok:   bool = false
}

struct Unit { }

struct Shown {
    var v: i32
}

extend Shown {
    pub fn repr(const self) -> string { return f"<shown {self.v}>" }
}

struct HoldsShown {
    var s: Shown
    var c: char
}

struct Conv {
    var v: i32

    fn op as (const self) -> string { return "conv" }
}

class Cls {
    pub var v: i32
}

struct Arr {
    var a: [i32; 2]
    var g: [[u8; 2]; 2]
}

struct N {
    var s: string
    var c: char
    var n: i32
}

struct O {
    var a: i32
    var b: i32?
    var w: P?
}

fn <T> show(const v: T) -> string {
    return f"{v}"
}

fn main() -> i32 {
    var p  = P { x: 1, y: -2 }
    var pr = Person { name: "Ada", age: 36, at: P { x: 3, y: 4 }, ok: true }
    var u  = Unit {}
    var hs = HoldsShown { s: Shown { v: 9 }, c: 'z' }
    var sh = Shown { v: 5 }
    var cv = Conv { v: 1 }
    var cl = Cls { v: 1 }
    var ar = Arr { a: [1, 2], g: [[1, 2], [3, 4]] }
    var tricky = N { s: "x\", n: 9 }", c: ',', n: 1 }
    var empty  = N { s: "", c: 'q', n: 0 }
    var some   = O { a: 1, b: 2, w: P { x: 5, y: 6 } }
    var none   = O { a: 1, b: null, w: null }
    println(f"{p}")
    println(f"{pr}")
    println(f"{u}")
    println(f"[{p:>20}]")
    println(f"[{p:*<20}]")
    println(f"{p:?}")
    println(f"{hs}")
    println(f"{sh} {cv}")
    println(show(P { x: 7, y: 8 }))
    println(f"{cl}")
    println(f"{ar}")
    println(f"{tricky}")
    println(f"{tricky:?}")
    println(f"{empty}")
    println(f"{some}")
    println(f"{none}")
    println(show(some))
    println(show(none))
    println(show(ar))
    println(show(tricky))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}P { x: 1, y: -2 }{{$}}
// CHECK-NEXT: {{^}}Person { name: "Ada", age: 36, at: P { x: 3, y: 4 }, ok: true }{{$}}
// CHECK-NEXT: {{^}}Unit {}{{$}}
// CHECK-NEXT: {{^}}[    P { x: 1, y: -2 }]{{$}}
// CHECK-NEXT: {{^}}[P { x: 1, y: -2 }***]{{$}}
// CHECK-NEXT: {{^}}P { x: 1, y: -2 }{{$}}
// CHECK-NEXT: {{^}}HoldsShown { s: "<shown 9>", c: 'z' }{{$}}
// CHECK-NEXT: {{^}}<shown 5> conv{{$}}
// CHECK-NEXT: {{^}}P { x: 7, y: 8 }{{$}}
// CHECK-NEXT: {{^}}Cls @ 0x{{[0-9a-f]+}}{{$}}
// CHECK-NEXT: {{^}}Arr { a: [1, 2], g: {{\[}}[1, 2], [3, 4]] }{{$}}
// CHECK-NEXT: {{^}}N { s: "x\", n: 9 }", c: ',', n: 1 }{{$}}
// CHECK-NEXT: {{^}}N { s: "x\", n: 9 }", c: ',', n: 1 }{{$}}
// CHECK-NEXT: {{^}}N { s: "", c: 'q', n: 0 }{{$}}
// CHECK-NEXT: {{^}}O { a: 1, b: 2, w: P { x: 5, y: 6 } }{{$}}
// CHECK-NEXT: {{^}}O { a: 1, b: null, w: null }{{$}}
// CHECK-NEXT: {{^}}O { a: 1, b: 2, w: P { x: 5, y: 6 } }{{$}}
// CHECK-NEXT: {{^}}O { a: 1, b: null, w: null }{{$}}
// CHECK-NEXT: {{^}}Arr { a: [1, 2], g: {{\[}}[1, 2], [3, 4]] }{{$}}
// CHECK-NEXT: {{^}}N { s: "x\", n: 9 }", c: ',', n: 1 }{{$}}
