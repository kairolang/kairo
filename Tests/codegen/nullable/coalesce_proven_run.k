// `y ?? z` with `z` known to hold a value is read as a `T`: returned, passed,
// used as an operand, stored in a field, chained, and as a pointer. The left
// operand still wins when it holds one, and an overload taking the `T?` is
// still the one chosen for it.

import std::io::println

struct Node { pub var v: i32 = 0 }
struct Pair { pub var x: i32 = 0 }

fn take(v: i32) -> i32 { return v }
fn pick(v: i32?) -> string { return "nullable" }
fn pick(v: i32) -> string { return "value" }

fn ret(a: i32?, b: i32?) -> i32 {
    if b? { return a ?? b }
    return -1
}

fn use(a: i32?, b: i32?) {
    if b? {
        println(f"argument {take(a ?? b)}")
        println(f"operand {(a ?? b) + 100}")
        var p = Pair { x: a ?? b }
        println(f"field {p.x}")
        var n: i32 = a ?? b
        println(f"initializer {n}")
        println(f"overload {pick(a ?? b)}")
    }
}

fn chain(a: i32?, b: i32?, c: i32?) -> i32 {
    if c? { return a ?? b ?? c }
    return -1
}

fn pointers(p: (*Node)?, q: (*Node)?) -> i32 {
    if q? {
        var n: *Node = p ?? q
        return n->v + (p ?? q)->v
    }
    return -1
}

fn <T> generic(a: T?, b: T?, d: T) -> T {
    if b? { return a ?? b }
    return d
}

fn main() -> i32 {
    println(f"return {ret(null, 2)} {ret(1, 2)} {ret(1, null)}")
    use(null, 5)
    use(4, 5)
    println(f"chain {chain(null, null, 3)} {chain(null, 2, 3)} {chain(1, 2, 3)}")

    var m = Node { v: 10 }
    var k = Node { v: 20 }
    println(f"pointer {pointers(null, &k)} {pointers(&m, &k)}")
    var none: i32? = null
    var seven: i32? = 7
    var eight: i32? = 8
    var zero = 0
    println(f"generic {generic(none, eight, zero)} {generic(seven, eight, zero)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      return 2 1 -1
// CHECK-NEXT: argument 5
// CHECK-NEXT: operand 105
// CHECK-NEXT: field 5
// CHECK-NEXT: initializer 5
// CHECK-NEXT: overload nullable
// CHECK-NEXT: argument 4
// CHECK-NEXT: operand 104
// CHECK-NEXT: field 4
// CHECK-NEXT: initializer 4
// CHECK-NEXT: overload nullable
// CHECK-NEXT: chain 3 2 1
// CHECK-NEXT: pointer 40 20
// CHECK-NEXT: generic 8 7
