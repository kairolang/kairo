// An f-string hole prints a tuple as its elements in parentheses, `(3, "x")`, alone and in a list, a set, a map, a
// struct and a generic body. An element prints as in a list: a string or char is quoted, the text of a `repr()` or an
// `op as` is not, a `T?` is its value or `null`, and a fixed array is its elements. One without a text prints its own
// type and address, and the others still print. Width, fill and alignment pad the whole text, and `?` changes nothing

import std::io::println

class Bare {
    var n: i32
    fn Bare(self, n: i32) {
        self.n = n
    }
}

class Shown {
    var n: i32
    fn Shown(self, n: i32) {
        self.n = n
    }

    pub fn repr(const self) -> string {
        return f"R{self.n}"
    }
}

class Named {
    var n: i32
    fn Named(self, n: i32) {
        self.n = n
    }

    pub fn op as (const self) -> string {
        return f"N{self.n}"
    }
}

// Not copied: a print that moved the element out would end it early
class Held {
    var name: string
    fn Held(self, name: string) {
        self.name = name
    }

    fn op finally (self) {
        println(f"end {self.name}")
    }

    pub fn repr(const self) -> string {
        return self.name.copy()
    }
}

struct Empty { }

struct Pair {
    var t: (i32, string)
}

struct Arrays {
    var o: [i32; 2]?
    var z: [Empty; 2]
}

enum Color { Red, Green }

enum Shape { Dot, Circle { r: i32 } }

var calls: i32 = 0

fn next() -> i32 {
    calls += 1
    return calls
}

fn made() -> (i32, string) = (3, "x")
fn nothing() { }
fn act(n: i32) { }

fn <T> text(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var t = (3, "x")
    println(f"{t}|{t:?}|{made()}|{text(t)}|{text(made())}")
    println(f"{t:>10}|{t:<10}|{t:*^12}|{t:>10?}|{t:2}|")

    var none: i32?    = null
    var some: i32?    = 4
    var word: string? = "a, b"
    println(f"{(none, some, word, "", 'c', "q\"")}")
    println(f"{(1, ("a", 2.5), true)}|{text((1, ("a", 2.5), true))}")
    println(
        f"{(Shown(1), Named(2), Color::Green, Empty {}, Pair { t: (5, "p") })}",
    )

    println(f"{(Shown(1), Named(2)):?}")

    var row:   ([i32; 2], [[i32; 2]; 2])  = ([1, 2], [[3, 4], [5, 6]])
    var maybe: [i32; 2]?                  = [7, 8]
    var words: ([char; 2], [i32; 2]?)     = (['p', 'q'], maybe)
    var zeros: ([Empty; 2], [string?; 2]) = ([Empty {}, Empty {}], ["s", null])
    println(f"{row}|{words}|{zeros}")
    println(f"{Arrays { o: [1, 2], z: [Empty {}, Empty {}] }}")

    var list: [(i32, string)]       = [(1, "a"), (2, "b")]
    var map:  {string: (i32, bool)} = {"k": (1, true)}
    var set:  {(i32, i32)}          = {(1, 2)}
    println(f"{list}|{map}|{set}|{text(list)}|{(set, map)}")
    println(f"{Pair { t: (1, "q") }}|{text(Pair { t: (1, "q") })}")

    // each element is evaluated once, in order
    println(f"{(next(), next(), next())}|{calls}")

    var bare: (Bare, i32, Bare?) = (Bare(1), 2, Bare(3))
    println(f"{bare}")
    println(f"{text(bare)}")
    var pair: ([Bare; 1], Shape) = ([Bare(1)], Shape::Circle { r: 2 })
    println(f"{pair}")
    var n: i32 = 1
    println(f"{(&n, 1)}")
    var f: fn(i32) = act
    println(f"{(f, 1)}|{(nothing(), 1)}")

    {
        var held = (Held("h"), 1)
        println(f"{held}|{held}|{text(held)}")
        println("last")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
//      CHECK: {{^}}(3, "x")|(3, "x")|(3, "x")|(3, "x")|(3, "x"){{$}}
// CHECK-NEXT: {{^}}  (3, "x")|(3, "x")  |**(3, "x")**|  (3, "x")|(3, "x")|{{$}}
// CHECK-NEXT: {{^}}(null, 4, "a, b", "", 'c', "q\""){{$}}
// CHECK-NEXT: {{^}}(1, ("a", 2.5), true)|(1, ("a", 2.5), true){{$}}
// CHECK-NEXT: {{^}}(R1, N2, Color::Green, Empty {}, Pair { t: (5, "p") }){{$}}
// CHECK-NEXT: {{^}}(R1, N2){{$}}
// CHECK-NEXT: {{^}}([1, 2], {{\[\[}}3, 4], [5, 6]])|(['p', 'q'], [7, 8])|([Empty {}, Empty {}], ["s", null]){{$}}
// CHECK-NEXT: {{^}}Arrays { o: [1, 2], z: [Empty {}, Empty {}] }{{$}}
// CHECK-NEXT: {{^}}[(1, "a"), (2, "b")]|{"k": (1, true)}|{(1, 2)}|[(1, "a"), (2, "b")]|({(1, 2)}, {"k": (1, true)}){{$}}
// CHECK-NEXT: {{^}}Pair { t: (1, "q") }|Pair { t: (1, "q") }{{$}}
// CHECK-NEXT: {{^}}(1, 2, 3)|3{{$}}
// CHECK-NEXT: {{^}}(Bare @ 0x{{[0-9a-f]+}}, 2, Bare @ 0x{{[0-9a-f]+}}){{$}}
// CHECK-NEXT: {{^}}(Bare @ 0x{{[0-9a-f]+}}, 2, Bare @ 0x{{[0-9a-f]+}}){{$}}
// CHECK-NEXT: {{^}}([Bare @ 0x{{[0-9a-f]+}}], Shape::Circle @ 0x{{[0-9a-f]+}}){{$}}
// CHECK-NEXT: {{^}}(i32 @ 0x{{[0-9a-f]+}}, 1){{$}}
// CHECK-NEXT: {{^}}(fn(i32) @ 0x{{[0-9a-f]+}}, 1)|(void @ 0x{{[0-9a-f]+}}, 1){{$}}
// CHECK-NEXT: {{^}}(h, 1)|(h, 1)|(h, 1){{$}}
// CHECK-NEXT: {{^}}last{{$}}
// CHECK-NEXT: {{^}}end h{{$}}
//  CHECK-NOT: {{.}}
