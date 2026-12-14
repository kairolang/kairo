// A nullable of a zero-sized type is one byte, its presence flag: an empty
// struct, a record of zero-sized fields, a one-variant plain enum, an empty
// array, a one-variant enum with a zero-sized payload, and a zero-sized class
// with a constructor and a destructor. An over-aligned one keeps its
// alignment. Null tests, `?.`, `??`, unwrap!, narrowing and assignment work
// on it, in a record field (one byte), an array element, a generic instance,
// a vector, a map's insert result and a generic function over T?. The
// class's constructor and destructor run once per value, never for a null.

import std::io::println

class Marker {
    pub fn tag(self) -> i32 = 7
}
struct Pair { var a: Marker; var b: Marker }
enum Plain { A }
enum One { A { e: Marker } }

var g_built: i32 = 0
var g_gone: i32 = 0

class Guard {
    fn Guard(self) { g_built += 1 }
    @copy fn Guard(self, const other: Self) { g_built += 1 }
    fn op finally(self) { g_gone += 1 }
}

struct Holder { var m: Marker?; var n: u8 }
struct <T> Box { var v: T?; var k: u8 }

fn <T> pick(x: T?, d: T) -> T {
    if x? {
        return x
    }
    return d
}

fn <T> wrap(x: T) -> T? = x
fn <T> size_in() -> usize = sizeof T?
fn <T> box_size() -> usize = sizeof Box<T>

fn <T> count_some(xs: [const T?;]) -> i32 {
    var n = 0
    for const *x in xs {
        if *x != null { n += 1 }
    }
    return n
}

fn main() -> i32 {
    println(f"size {sizeof Marker?} {sizeof Pair?} {sizeof Plain?} {sizeof [Marker; 0]?} {sizeof [Marker; 3]?} {sizeof One?}")
    println(f"align {alignof Marker?} {sizeof [u64; 0]?} {alignof [u64; 0]?}")
    println(f"record {sizeof Holder} {sizeof [Marker?; 3]} {sizeof Box<Marker>} {sizeof Box<u32>}")
    var bx = Box<Marker> { v: Marker {}, k: 5 }
    println(f"box {bx.v != null} {bx.k}")

    var a: Marker? = Marker {}
    var b: Marker? = null
    println(f"test {a != null} {b == null} {a?} {!b?}")
    println(f"chain {a?.tag() ?? 0} {b?.tag() ?? 0} {(b ?? Marker {}).tag()} {unwrap!(a).tag()}")
    if a? {
        println(f"narrow {a.tag()}")
    }
    b = a
    a = null
    println(f"assign {a == null} {b != null} {pick<Marker>(b, Marker {}).tag()} {pick<Marker>(a, Marker {}).tag()}")

    var h = Holder { m: Marker {}, n: 9 }
    var h2 = Holder { m: null, n: 4 }
    println(f"field {h.m != null} {h.n} {h2.m == null} {h2.n}")

    var arr: [Marker?; 3] = [null, Marker {}, null]
    println(f"array {arr[0] == null} {arr[1] != null} {arr[2] == null} {count_some<Marker>(arr[..])}")

    var v: [Marker?]
    for var i: i32 = 0; i < 5; ++i {
        if i % 2 == 0 { v.push(Marker {}) } else { v.push(null) }
    }
    var top? = v.pop()
    println(f"vector {v.size()} {count_some<Marker>(v[..])} {top?} {top? && top != null}")

    var w? = wrap<Marker>(Marker {})
    var set: {u64: Marker}
    var first? = set.insert(5, Marker {})
    var again? = set.insert(5, Marker {})
    println(f"generic {w != null} {size_in<Marker>()} {size_in<u32>()} {box_size<Marker>()} {first == null} {again != null} {set.size()}")

    {
        var gn: Guard? = null
        var gs: Guard? = Guard()
        var gc? = gs
        println(f"guard {sizeof Guard?} {gn == null} {gs != null} {gc != null} {g_built}")
    }
    println(f"guard {g_built} {g_gone}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      size 1 1 1 1 1 1
// CHECK-NEXT: align 1 8 8
// CHECK-NEXT: record 2 3 2 12
// CHECK-NEXT: box true 5
// CHECK-NEXT: test true true true true
// CHECK-NEXT: chain 7 0 7 7
// CHECK-NEXT: narrow 7
// CHECK-NEXT: assign true true 7 7
// CHECK-NEXT: field true 9 true 4
// CHECK-NEXT: array true true true 1
// CHECK-NEXT: vector 4 2 true true
// CHECK-NEXT: generic true 1 8 2 true true 1
// CHECK-NEXT: guard 1 true true true 3
// CHECK-NEXT: guard 3 3
