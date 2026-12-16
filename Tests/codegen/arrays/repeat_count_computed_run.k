// The count of a repeat literal takes the values an array length takes: a
// size, an alignment, an eval fn's call and arithmetic over them, into a fixed
// array, a vector, a slice, a field and a generic value argument. With no
// declared type the literal is the fixed array of that many elements.

import std::io::println

struct Pair {
    var a: i64
    var b: i32
}

eval fn three() -> usize {
    return 3
}

class Holder {
    pub var f: [u8; sizeof i64] = [2; sizeof i64]
    fn Holder(self) { }
}

class <eval A: [u8; 4]> Table {
    fn Table(self) { }
    pub fn last(self) -> u8 {
        return A[3]
    }
}

fn sum(const s: [const u8;]) -> i32 {
    var t: i32 = 0
    for x in s {
        t += x
    }

    return t
}

fn main() -> i32 {
    var a: [u8; 4]           = [1; sizeof i32]
    var b: [u8; sizeof Pair] = [1; sizeof Pair]
    var c: [u8; 3]           = [1; three()]
    var d: [u8; 7]           = [1; three() * 2 + 1]
    var e: [u8; 8]           = [1; alignof i64]
    println(f"{sum(a)} {sum(b)} {sum(c)} {sum(d)} {sum(e)}")

    var v: [i32]   = [5; three()]
    var i          = [1 as u8; sizeof i32]
    var j: [u8; 4] = [0; 4]
    println(f"{v.size()} {v[2]} {i.size()} {sizeof i == sizeof j}")
    var w: [const u8;] = [2; sizeof i32]
    println(f"{sum(w)} {sum(Holder().f)}")

    var t = Table<[9; sizeof i32]>()
    println(f"{t.last()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      4 16 3 7 8
// CHECK-NEXT: 3 5 4 true
// CHECK-NEXT: 8 16
// CHECK-NEXT: 9
