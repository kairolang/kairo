// An f-string hole prints a container as its elements in its own brackets: `[a, b]` for a vector and a slice,
// `{a, b}` for a set, `{k: v}` for a map. An element gives the text an f-string gives it; a string or
// char, a key too, is quoted. A `[u8]` prints its numbers: its bytes need not be text. The container's own text has no
// quotes, under `?` and in a struct's field, and neither has the text of a class that converts to string. So the text of
// a struct that holds a list of itself grows with the number of its levels.

import std::io::println

class Named {
    var n: i32
    fn Named(self, n: i32) {
        self.n = n
    }

    pub fn op as (const self) -> string {
        return f"N{self.n}"
    }
}

class Both {
    var n: i32
    fn Both(self, n: i32) {
        self.n = n
    }

    pub fn repr(const self) -> string {
        return f"R{self.n}"
    }

    pub fn op as (const self) -> string {
        return f"A{self.n}"
    }
}

class OnlyRepr {
    var n: i32
    fn OnlyRepr(self, n: i32) {
        self.n = n
    }

    pub fn repr(const self) -> string {
        return f"O{self.n}"
    }
}

class Owner {
    var name: string
    fn Owner(self, name: string) {
        self.name = name
    }

    @move fn Owner(self, o: Self) = default
    pub fn op as (const self) -> string {
        return self.name.copy()
    }
}

struct Holder { var items: [i32] }
struct Tree {
    var kids: [Tree]
    var s:    string
}

struct Raw { var b: [u8] }
struct Point {
    var x: i32
    var y: i32
}

enum Color { Red, Green }

fn <T> show(const x: T) {
    println(f"generic: {x}")
}

fn fixed(const v: [string]) {
    println(f"const: {v}")
}

fn sum(const s: [const i32;]) -> i32 {
    var t = 0
    for x in s {
        t += x
    }

    return t
}

fn bump(s: [i32;]) {
    s[0] += 10
}

fn chain(depth: i32) -> Tree {
    var t = Tree { kids: [], s: "x" }
    if depth > 0 {
        t.kids.push(chain(depth - 1))
    }

    return t
}

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    println(f"{v}")
    println(f"{v:?}")
    var e: [i32]
    println(f"{e}")
    var s: [string] = ["a", "b"]
    println(f"{s}")
    fixed(s)
    var f: [f64] = [1.5, 2.0]
    println(f"{f}")
    var n: [Named] = [Named(1), Named(2)]
    println(f"{n}")
    var bo: [Both] = [Both(1)]
    println(f"{bo}")
    var on: [OnlyRepr] = [OnlyRepr(4)]
    println(f"{on}")
    var ow: [Owner]
    ow.push(Owner("mine"))
    println(f"{ow}")
    var vv: [[i32]] = [[1, 2], [3], []]
    println(f"{vv}")
    println(f"{Holder { items: [4, 5] }}")
    show(v)
    var m: {string: i32} = {"k": 1, "l": 2}
    println(f"{m}")
    var em: {string: i32}
    println(f"{em}")
    var mv: {i32: [i32]} = {1: [2, 3], 4: []}
    println(f"{mv}")
    var h: {i32} = {7, 8}
    println(f"{h}")
    var eh: {i32}
    println(f"{eh}")
    var w: [i32;] = v
    println(f"{w}")
    var cw: [const i32;] = v
    println(f"{cw}")
    println(f"{v[1..]}")
    println(f"{v:>12}|")
    println(f"{v:>12?}|")
    bump(v)
    println(f"{sum(v)} {v}")
    var a = [1, 2, 3]
    println(f"{a[..]}")
    var ch: [char] = ['a', 'b']
    println(f"{ch}")
    var esc: [string] = ["a, b", "say \"hi\"", ""]
    println(f"{esc} {esc[1..]}")
    var os: [string?] = ["a", null]
    println(f"{os}")
    var hs: {string} = {"a"}
    println(f"{hs}")
    var bo2: [bool] = [true, false]
    println(f"{bo2}")
    var wide: [u128] = [5]
    var neg:  [i128] = [-5]
    println(f"{wide} {neg}")
    var by: [u8] = [72, 255, 254]
    println(f"{by} {by[..]} {Raw { b: [65, 66] }} {by:>15}|")
    show(by)
    var co: [Color] = [Color::Red, Color::Green]
    println(f"{co}")
    var pt: [Point] = [Point { x: 1, y: 2 }]
    println(f"{pt}")
    var o: [i32?] = [3, null]
    println(f"{o}")
    var ov: [[string]?] = [["a"], null]
    println(f"{ov}")
    var mo: {string: Point?} = {"k": Point { x: 1, y: 2 }, "l": null}
    println(f"{mo}")
    println(f"{chain(2)}")
    var deep = f"{chain(19)}"
    println(f"{deep.size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines --strict-whitespace
//      CHECK:[1, 2, 3]
// CHECK-NEXT:[1, 2, 3]
// CHECK-NEXT:[]
// CHECK-NEXT:["a", "b"]
// CHECK-NEXT:const: ["a", "b"]
// CHECK-NEXT:[1.5, 2]
// CHECK-NEXT:[N1, N2]
// CHECK-NEXT:[R1]
// CHECK-NEXT:[O4]
// CHECK-NEXT:[mine]
// CHECK-NEXT:{{\[\[}}1, 2], [3], []{{\]}}
// CHECK-NEXT:Holder { items: [4, 5] }
// CHECK-NEXT:generic: [1, 2, 3]
// CHECK-NEXT:{"k": 1, "l": 2}
// CHECK-NEXT:{}
// CHECK-NEXT:{1: [2, 3], 4: []}
// CHECK-NEXT:{7, 8}
// CHECK-NEXT:{}
// CHECK-NEXT:[1, 2, 3]
// CHECK-NEXT:[1, 2, 3]
// CHECK-NEXT:[2, 3]
// CHECK-NEXT:   [1, 2, 3]|
// CHECK-NEXT:   [1, 2, 3]|
// CHECK-NEXT:16 [11, 2, 3]
// CHECK-NEXT:[1, 2, 3]
// CHECK-NEXT:['a', 'b']
// CHECK-NEXT:["a, b", "say \"hi\"", ""] ["say \"hi\"", ""]
// CHECK-NEXT:["a", null]
// CHECK-NEXT:{"a"}
// CHECK-NEXT:[true, false]
// CHECK-NEXT:[5] [-5]
// CHECK-NEXT:[72, 255, 254] [72, 255, 254] Raw { b: [65, 66] }  [72, 255, 254]|
// CHECK-NEXT:generic: [72, 255, 254]
// CHECK-NEXT:[Color::Red, Color::Green]
// CHECK-NEXT:[Point { x: 1, y: 2 }]
// CHECK-NEXT:[3, null]
// CHECK-NEXT:{{\[\[}}"a"], null]
// CHECK-NEXT:{"k": Point { x: 1, y: 2 }, "l": null}
// CHECK-NEXT:Tree { kids: [Tree { kids: [Tree { kids: [], s: "x" }], s: "x" }], s: "x" }
// CHECK-NEXT:500
