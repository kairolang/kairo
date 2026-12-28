// Every container of the builtin library but a list and a slice of u8 has a public
// `op as -> string` and meets ToString: the text an f-string prints. Bytes keep what they
// spell under `as string`, and pick the slice where an overload also takes a string.

import std::io::println

fn f(const s: string) -> string {
    return f"string {s}"
}

fn f(s: [const u8;]) -> string {
    return f"bytes {s.size()}"
}

fn g(const s: string) -> string {
    return f"string {s}"
}

fn g(s: [const i32;]) -> string {
    return f"slice {s.size()}"
}

fn <T impl ToString> show(const x: T) {
    println(x as string)
}

fn <T> either(const x: T) requires T impl Repr || T impl ToString {
    println(f"{x}")
}

struct Pair {
    var a: [i32]
    var b: {string: i32}
}

class <T> Bag {
    pub var items: [T]

    pub fn text(const self) -> string {
        return f"{self.items}"
    }
}

// Its repr() cannot run on a const element: a list of it has no text, and none is asked for.
class Mut {
    pub var n: i32 = 0

    pub fn repr(self) -> string {
        self.n += 1
        return "m"
    }
}

fn main() -> i32 {
    var v:  [i32]         = [1, 2, 3]
    var s:  [string]      = ["a, b", "c"]
    var vv: [[i32]]       = [[1], [2, 3]]
    var m:  {string: i32} = {"k": 1}
    var u:  {i32}         = {7}
    var e:  [i32]
    var n:  [i32?]        = [1, null]

    // CHECK: [1, 2, 3] ["a, b", "c"] {{\[\[}}1], [2, 3]] {"k": 1} {7} [] [1, null] [1, 2]
    println(f"{v} {s} {vv} {m} {u} {e} {n} {v[0..2]}")
    // CHECK-NEXT: [1, 2, 3]
    println(v as string)
    // CHECK-NEXT: ["a, b", "c"]
    println(s as string)
    // CHECK-NEXT: {{\[\[}}1], [2, 3]]
    println(vv as string)
    // CHECK-NEXT: {"k": 1}
    println(m as string)
    // CHECK-NEXT: {7}
    println(u as string)
    // CHECK-NEXT: []
    println(e as string)
    // CHECK-NEXT: [1, null]
    println(n as string)
    // CHECK-NEXT: [1, 2]
    println(v[0..2] as string)
    // CHECK-NEXT: Pair { a: [4], b: {"z": 9} }
    println(f"{Pair { a: [4], b: {"z": 9} }}")

    var b: [u8] = [65, 66]
    // CHECK-NEXT: [65, 66] [65]
    println(f"{b} {b[0..1]}")
    // CHECK-NEXT: AB AB A A
    println(f"{b as string} {string(b)} {b[0..1] as string} {string(b[0..1])}")
    var bb: [[u8]] = [[65, 66], [67]]
    // CHECK-NEXT: {{\[\[}}65, 66], [67]] {{\[\[}}65, 66], [67]]
    println(f"{bb} {bb as string}")

    // CHECK-NEXT: bytes 2, slice 3, slice 1
    println(f"{f(b)}, {g(v)}, {g(v[0..1])}")

    // CHECK-NEXT: [1, 2, 3]
    show(v)
    // CHECK-NEXT: {"k": 1}
    show(m)
    // CHECK-NEXT: [1]
    show(v[0..1])
    // CHECK-NEXT: ["a, b", "c"]
    either(s)

    var x = Bag<i32>()
    x.items.push(5)
    var y = Bag<u8>()
    y.items.push(65)
    // CHECK-NEXT: [5] [65]
    println(f"{x.text()} {y.text()}")

    var a: [Mut] = [Mut()]
    // CHECK-NEXT: 1
    println(f"{a.size()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
