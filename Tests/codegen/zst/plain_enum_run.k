// A closed plain enum with one variant and no `derives` holds no byte: its
// one value is a constant. `match`, `==`, `as` to and from an integer and
// an f-string hole read that constant; a record field and an array element
// of it take no byte, a vector of it holds its length only, and a generic
// instance holding it sizes without it. Its nullable is sized like any
// zero-sized type's. One with a discriminant reads that value. An `@open`
// one-variant enum keeps u32 and a `derives` one the word it names.

import std::io::println

enum Plain { A }
enum Far { A = 300 }
@open enum Opened { A }
enum Byte derives u8 { A }

struct Marker {}
struct Pair { var p: Plain; var x: u16 }
struct <T> Box { var v: T; var k: u8 }

fn <T> id(x: T) -> T { return x }

fn score(p: Plain) -> i32 = match p {
    case .A => 7
}

fn main() -> i32 {
    println(f"size {sizeof Plain} {alignof Plain} {sizeof Far} {sizeof Opened} {sizeof Byte}")
    println(f"record {sizeof Pair} {sizeof [Plain; 4]} {sizeof Box<Plain>} {sizeof Plain? == sizeof Marker?}")

    var p = Plain::A
    var u: u8 = 0
    var q = u as Plain
    println(f"value {p as u8} {p as u32} {q as u8} {Far::A as u16} {Opened::A as u32} {Byte::A as u8} {p}")
    println(f"compare {p == Plain::A} {p == q} {score(p)}")

    var r = Pair { p: Plain::A, x: 513 }
    var arr: [Plain; 4] = [Plain::A, Plain::A, Plain::A, Plain::A]
    var b = Box<Plain> { v: id(Plain::A), k: 9 }
    println(f"fields {r.x} {score(r.p)} {arr[3] as u8} {b.k} {score(b.v)}")

    var v: [Plain]
    for var i: i32 = 0; i < 5; ++i { v.push(Plain::A) }
    var n = 0
    for const *x in v {
        if *x == Plain::A { n += 1 }
    }
    var last? = v.pop()
    println(f"vector {n} {v.size()} {last?}")

    var o: Plain? = Plain::A
    var none: Plain? = null
    println(f"nullable {o != null} {none == null}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      size 0 1 0 4 1
// CHECK-NEXT: record 2 0 1 true
// CHECK-NEXT: value 0 0 0 300 0 0 Plain::A
// CHECK-NEXT: compare true true 7
// CHECK-NEXT: fields 513 7 0 9 7
// CHECK-NEXT: vector 5 4 true
// CHECK-NEXT: nullable true true
