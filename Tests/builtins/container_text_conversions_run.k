// A container's elements are the text of an f-string hole that has no other. A `repr()` that a program declares on a
// container, and a `repr()` or an `op as` to string of a class derived from one, comes first, in a struct's field, in a
// container and in a generic body too. `as string` on a container is the library's text, whatever its `repr()` says, and
// the conversion takes no part in a call: an overload for a slice is taken. Bytes convert to the text they spell and meet
// no interface. The name the library uses for the text means nothing in a program's own class.

import std::io::println

fn number(s: string) {
    println("string")
}

fn number(s: [i32;]) {
    println("slice")
}

fn bytes(const s: string) {
    println("string")
}

fn bytes(s: [const u8;]) {
    println("slice")
}

class Built {
    var from: string
    fn Built(self, s: string) {
        self.from = "string"
    }

    fn Built(self, s: [const u8;]) {
        self.from = "slice"
    }
}

class Sink {
    fn Sink(self) { }
    fn add(self, const x: string) {
        println("string")
    }

    fn add(self, x: [const u8;]) {
        println("slice")
    }

    fn op += (self, const x: string) {
        println("string")
    }

    fn op += (self, x: [const u8;]) {
        println("slice")
    }
}

type Row = [i32]
extend Row {
    pub fn repr(const self) -> string {
        return "row"
    }
}

extend [i64] impl Repr {
    pub fn repr(const self) -> string {
        return "own"
    }
}

extend {i32} {
    pub fn repr(const self) -> string {
        return "set"
    }
}

extend {string: i32} {
    pub fn repr(const self) -> string {
        return "map"
    }
}

extend [i32;] {
    pub fn repr(const self) -> string {
        return "slice"
    }
}

extend [bool] {
    pub fn repr(const self) -> string {
        return "bits"
    }
}

struct Rows { var v: Row }

interface Show {
    fn repr(const self) -> string
}

fn <T impl Show> shown(const x: T) {
    println("show")
}

fn shown(s: [u8;]) {
    println("slice")
}

fn <T> has_show(const x: T) {
    eval if T impl Show {
        println("show")
    } else {
        println("no show")
    }
}

fn <T> text(const x: T) -> string {
    return f"{x}"
}

class Named derives [i16] {
    fn Named(self) { }
    pub fn op as (const self) -> string {
        return "named"
    }
}

class Plain derives [u16] {
    fn Plain(self) { }
}

class Bag derives {i16} {
    fn Bag(self) { }
    pub fn op as (const self) -> string {
        return "bag"
    }
}

class Tagged {
    var tags: Bag
    fn Tagged(self) {
        self.tags = Bag()
    }

    pub fn repr(const self) -> string {
        return f"Tagged({self.tags})"
    }
}

class Packet derives [u8] {
    fn Packet(self) { }
    pub fn op as (const self) -> string {
        return "packet"
    }
}

class Mine {
    fn Mine(self) { }
    fn fmt_elements_(const self) -> string {
        return "called"
    }
}

class Hides derives [u8] {
    fn Hides(self) { }
    fn fmt_elements_(const self) -> string {
        return "called"
    }
}

fn main() -> i32 {
    var v: [u8]        = [65, 66]
    var s: [u8;]       = v
    var c: [const u8;] = v
    println(v as string)
    println(s as string)
    println(c as string)
    println(string(v))
    println("abc".bytes() as string)
    var n: [i32] = [1]
    number(n)
    bytes(v)
    println(Built(v).from)
    var t = Sink()
    t.add(v)
    t.add("a")
    t += v
    shown(v)
    has_show(v)
    println(n as string)
    println(f"{n}|{n:>6}|{n:?}")
    var w: [i64] = [2]
    println(f"{w as string}|{w}|{w:?}")
    var h:  {i32}         = {1}
    var m:  {string: i32} = {"a": 1}
    var ns: [i32;]        = n
    println(f"{h} {m} {ns}")
    println(f"{Rows { v: [1] }}")
    var nested: [[i32]] = [[1]]
    println(f"{nested}")
    var maybe: [i32]? = [1]
    if maybe != null {
        println(f"{maybe}")
    }

    println(text(n))
    var b: [bool] = [true]
    println(f"{b}|{b:?}")
    var a = Named()
    a.push(1)
    println(f"{a}|{a as string}|{text(a)}")
    var p = Plain()
    p.push(3)
    println(f"{p}|{text(p)}")
    println(f"{Tagged()}")
    var mine = Mine()
    println(f"{mine}|{text(mine)}")
    var hides = Hides()
    hides.push(9)
    println(f"{hides}|{text(hides)}")
    var pack = Packet()
    pack.push(255)
    println(f"{pack}|{text(pack)}|{pack:?}")
    println(f"{v}|{text(v)}|{s}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
//      CHECK: AB
// CHECK-NEXT: AB
// CHECK-NEXT: AB
// CHECK-NEXT: AB
// CHECK-NEXT: abc
// CHECK-NEXT: slice
// CHECK-NEXT: slice
// CHECK-NEXT: slice
// CHECK-NEXT: slice
// CHECK-NEXT: string
// CHECK-NEXT: slice
// CHECK-NEXT: slice
// CHECK-NEXT: no show
// CHECK-NEXT: [1]
// CHECK-NEXT: row|   row|"row"
// CHECK-NEXT: [2]|own|"own"
// CHECK-NEXT: set map slice
// CHECK-NEXT: Rows { v: "row" }
// CHECK-NEXT: [row]
// CHECK-NEXT: row
// CHECK-NEXT: row
// CHECK-NEXT: bits|"bits"
// CHECK-NEXT: named|named|named
// CHECK-NEXT: [3]|[3]
// CHECK-NEXT: Tagged(bag)
// CHECK-NEXT: Mine @ [[M:0x[0-9a-f]+]]|Mine @ [[M]]
// CHECK-NEXT: [9]|[9]
// CHECK-NEXT: packet|packet|[255]
// CHECK-NEXT: [65, 66]|[65, 66]|[65, 66]
