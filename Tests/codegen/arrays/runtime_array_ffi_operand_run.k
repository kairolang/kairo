// The length check of an `ffi "c"` call reads the arguments an extent names ahead
// of the call. Each shape of argument is evaluated once, in the order written,
// and made, moved and ended as often as without the check: an array literal, an
// array in a temporary, and a place in a container, which is formed after the
// arguments that follow it.

import std::io::println

struct Dims {
    var d: [usize; 2]
    var z: i32
}

struct Rows {
    var rows:  [[usize; 2]; 2]
    var inner: Dims
}

struct Part {
    var n: usize
    var s: string
}

class Tick {
    var n: usize

    fn Tick(self, n: usize) {
        self.n = n
        println(f"make {n}")
    }

    @move fn Tick(self, other: Self) {
        self.n = other.n
        println(f"move {self.n}")
    }

    fn op finally(self) {
        println(f"end {self.n}")
    }

    fn len(const self) -> usize {
        return self.n
    }
}

fn dims() -> Dims {
    return Dims { d: [2, 2], z: 0 }
}

fn rows() -> Rows {
    return Rows { rows: [[2, 2], [1, 3]], inner: Dims { d: [4, 1], z: 0 } }
}

@no_inline
fn say(n: i32) -> i32 {
    println(f"say {n}")
    return n
}

@no_inline
fn at(n: usize) -> usize {
    println(f"at {n}")
    return n
}

@no_inline
fn name(n: i32) -> string {
    println(f"name {n}")
    return f"a name too long to be held in place {n}"
}

ffi "c" fn of_dims(const d: [usize; 2], const a: [i32; d[0] * d[1]], k: i32) -> i32 {
    return a[a.size() - 1] * 100 + d[0] as i32 * 10 + k
}

ffi "c" fn of_ticks(const t: [Tick; 2], const a: [i32; t[0].len() * t[1].len()], k: i32) -> i32 {
    return a[3] * 10 + k
}

ffi "c" fn of_names(const s: [string; 2], const a: [i32; s[0].size()], k: i32) -> i32 {
    println(s[1])
    return a[2] * 10 + k
}

ffi "c" fn of_inout(@inout n: usize, const a: [i32; n], k: i32) -> i32 {
    n += 1
    return a[1] * 10 + k
}

ffi "c" fn of_target(n: *usize, const a: [i32; *n], k: i32) -> i32 {
    *n += 1
    return a[1] * 10 + k
}

ffi "c" fn of_string(const s: string, const a: [i32; s.size()], k: i32) -> i32 {
    return a[1] * 10 + k
}

ffi "c" fn of_value(n: usize, const a: [i32; n], k: i32) -> i32 {
    return a[1] * 10 + k
}

ffi "c" fn second(const d: [usize; 2], const a: [i32; d[0]]) -> *const usize {
    return &d[1]
}

fn literals() {
    var four  = [1, 2, 3, 4]
    var three = [4, 5, 6]
    var two   = [4, 5]
    println(
        f"literal {of_dims([2, 2], four, 0)} {of_dims([2, 2], four, say(1))}",
    )

    println(f"calls {of_dims([at(2), at(1)], two, 0)}")
    println(f"ordered {of_dims([at(2), at(1)], two, say(1))}")
    println(f"repeat {of_dims([at(2); 2], four, 0)}")
    println(f"ticks {of_ticks([Tick(2), Tick(2)], four, 1)}")
    println(f"names {of_names(["abc", name(1)], three, 1)}")
    println(f"trimmed {of_names(["abc", name(2).trim()], three, say(1))}")
    // the result points into the literal, which the statement still holds
    println(f"result {*second([2, 7], two)}")
}

fn temporaries(first: bool) {
    var four  = [1, 2, 3, 4]
    var three = [4, 5, 6]
    println(
        f"field {of_dims(dims().d, four, 0)} {of_dims((dims().d), four, 0)}",
    )

    println(f"nested {of_dims(rows().inner.d, four, 0)}")
    println(f"row {of_dims(rows().rows[1], three, 0)}")
    var a: [usize; 2] = [2, 2]
    var b: [usize; 2] = [4, 1]
    println(f"picked {of_dims(if (first) => a else => b, four, 0)}")
}

fn places() {
    var four          = [1, 2, 3, 4]
    var three         = [4, 5, 6]
    var two           = [4, 5]
    var list: [usize] = [2, 2]
    println(
        f"list {of_inout(&list[0], two, say(1))} {of_target(&list[1], two, say(2))}",
    )

    println(f"after {list[0]} {list[1]}")

    var map: {string: usize} = {"k": 2}
    println(
        f"map {of_inout(&map["k"], two, say(1))} {of_target(&map["k"], three, say(2))}",
    )

    println(f"after {map["k"]}")

    var array: [usize; 2] = [2, 2]
    var slice             = array[0..2]
    println(
        f"slice {of_inout(&slice[0], two, say(1))} {of_target(&slice[1], two, say(2))}",
    )

    println(f"array {of_inout(&array[0], three, say(1))} {array[0]} {array[1]}")

    var n: usize = 2
    var *p       = &n
    println(
        f"pointee {of_inout(&*p, two, say(1))} {of_target(p, three, say(2))} {n}",
    )

    var names: [string] = ["ab", "cde"]
    println(
        f"string {of_string(names[0], two, say(1))} {of_string(names[1], three, 2)}",
    )

    println(f"byte {of_value(names[0][0] as usize - 95, two, say(1))}")

    var parts: [Part] = [Part { n: 2, s: "ab" }]
    println(
        f"part {of_inout(&parts[0].n, two, say(1))} {of_string(parts[0].s, two, say(2))}",
    )

    println(f"copied {of_value(parts[0].n, three, say(1))}")

    var pair = (2 as usize, "ab")
    println(
        f"tuple {of_inout(&pair.0, two, say(1))} {of_string(pair.1, two, say(2))} {pair.0}",
    )

    var held: [Dims] = [dims()]
    println(
        f"dims {of_dims(held[0].d, four, say(1))} {of_dims(held[at(0)].d, four, say(2))}",
    )
}

fn main() -> i32 {
    literals()
    temporaries(true)
    places()
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: say 1
// CHECK-NEXT: literal 420 421
// CHECK-NEXT: at 2
// CHECK-NEXT: at 1
// CHECK-NEXT: calls 520
// CHECK-NEXT: at 2
// CHECK-NEXT: at 1
// CHECK-NEXT: say 1
// CHECK-NEXT: ordered 521
// CHECK-NEXT: at 2
// CHECK-NEXT: at 2
// CHECK-NEXT: repeat 420
// CHECK-NEXT: make 2
// CHECK-NEXT: make 2
// CHECK-NEXT: ticks 41
// CHECK-NEXT: end 2
// CHECK-NEXT: end 2
// CHECK-NEXT: name 1
// CHECK-NEXT: a name too long to be held in place 1
// CHECK-NEXT: names 61
// CHECK-NEXT: name 2
// CHECK-NEXT: say 1
// CHECK-NEXT: a name too long to be held in place 2
// CHECK-NEXT: trimmed 61
// CHECK-NEXT: result 7
// CHECK-NEXT: field 420 420
// CHECK-NEXT: nested 440
// CHECK-NEXT: row 610
// CHECK-NEXT: picked 420
// CHECK-NEXT: say 1
// CHECK-NEXT: say 2
// CHECK-NEXT: list 51 52
// CHECK-NEXT: after 3 3
// CHECK-NEXT: say 1
// CHECK-NEXT: say 2
// CHECK-NEXT: map 51 52
// CHECK-NEXT: after 4
// CHECK-NEXT: say 1
// CHECK-NEXT: say 2
// CHECK-NEXT: slice 51 52
// CHECK-NEXT: say 1
// CHECK-NEXT: array 51 4 3
// CHECK-NEXT: say 1
// CHECK-NEXT: say 2
// CHECK-NEXT: pointee 51 52 4
// CHECK-NEXT: say 1
// CHECK-NEXT: string 51 52
// CHECK-NEXT: say 1
// CHECK-NEXT: byte 51
// CHECK-NEXT: say 1
// CHECK-NEXT: say 2
// CHECK-NEXT: part 51 52
// CHECK-NEXT: say 1
// CHECK-NEXT: copied 51
// CHECK-NEXT: say 1
// CHECK-NEXT: say 2
// CHECK-NEXT: tuple 51 52 3
// CHECK-NEXT: say 1
// CHECK-NEXT: at 0
// CHECK-NEXT: say 2
// CHECK-NEXT: dims 421 422
