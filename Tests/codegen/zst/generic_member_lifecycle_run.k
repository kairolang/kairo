// A field whose type a generic argument decides lives like any other member
// of its record in every instance: with a zero-sized class argument that has
// a constructor, copy, move or destructor it is built in field order,
// destroyed in reverse after the record's own destructor body, copied,
// moved and assigned once per record copy, move and assignment, at the
// record's address plus its offsetof. A sized argument with the same
// lifecycle gives the same order. Instances are written and inferred, and
// one is named only inside a generic body.

import std::io::println

var log:  string
var seen: usize  = 0

fn note(c: char) {
    log.push(c)
}

fn flush(const what: string) {
    println(f"{what}: {log}")
    log = ""
}

// zero-sized: no fields
class Guard {
    fn Guard(self) {
        seen = &self as usize
        note('g')
    }

    @copy fn Guard(self, const other: Self) {
        note('c')
    }

    fn op finally(self) {
        note('d')
    }
}

// sized, with Guard's lifecycle
class Heavy {
    var v: u8 = 0

    fn Heavy(self) {
        seen = &self as usize
        note('g')
    }

    @copy fn Heavy(self, const other: Self) {
        self.v = other.v
        note('c')
    }

    fn op finally(self) {
        note('d')
    }
}

class Mover {
    fn Mover(self) {
        note('m')
    }

    @move fn Mover(self, other: Self) {
        note('v')
    }

    fn op finally(self) {
        note('x')
    }
}

class Pre {
    var v: u8 = 0

    fn Pre(self) {
        note('p')
    }

    @copy fn Pre(self, const other: Self) {
        self.v = other.v
        note('P')
    }

    fn op finally(self) {
        note('q')
    }
}

class Post {
    var v: u8 = 0

    fn Post(self) {
        note('r')
    }

    @copy fn Post(self, const other: Self) {
        self.v = other.v
        note('R')
    }

    fn op finally(self) {
        note('s')
    }
}

fn tick(c: char) -> u8 {
    note(c)
    return 7
}

struct <T> Rec { var a: Pre; var g: T; var n: u8 = tick('t'); var b: Post }

struct <T> Moving { var a: Pre; var m: T; var b: Post }

struct <T> Outer { var r: Rec<T>; var g: T }

struct <T> Many { var gs: [T; 3]; var y: u8 }

// named only inside deep()
struct <T> Deep { var k: u8; var g: T }

class <T> Own {
    var a: Pre
    var g: T

    fn Own(self) {
        note('o')
    }

    fn op finally(self) {
        note('O')
    }
}

fn <T> make() -> Moving<T> = Moving<T> {}

fn <T> take(m: Moving<T>) -> u8 = m.b.v

fn <T> deep() -> bool {
    var d = Deep<T> { k: 1 }
    flush("deep")
    return seen == (offsetof d.g) as usize
}

fn <T> run(const name: string) -> i32 {
    println(name)
    var at = false
    {
        var r = Rec<T> {}
        at = seen == (offsetof r.g) as usize && &r.g as usize == seen
        flush("build")
        var s = r
        flush("copy")
        s = r
        flush("assign")
    }

    flush("drop")

    {
        var r = Rec<T> { n: 3 }
        flush("literal")
    }

    flush("drop")

    {
        var o = Outer<T> {}
        flush("outer")
        var p = o
        flush("outer copy")
    }

    flush("drop")

    {
        var rs: [Rec<T>; 2] = [Rec<T> {}, Rec<T> {}]
        flush("array")
    }

    flush("drop")

    {
        var m = Many<T> { y: 1 }
        flush("many")
        var n = m
        flush("many copy")
    }

    flush("drop")

    {
        var o = Own<T>()
        flush("own")
    }

    flush("drop")

    var d = deep<T>()
    flush("drop")
    return if (at && d) => (0) else => 1
}

fn main() -> i32 {
    if run<Guard>("zero-sized") != 0 {
        return 1
    }

    if run<Heavy>("sized") != 0 {
        return 2
    }

    {
        var m = make<Mover>()
        flush("make")
        var k = take(m)
        flush("move")
    }

    flush("drop")

    if sizeof Rec<Guard> != 3 || sizeof Rec<Heavy> != 4 || offsetof Rec<Guard>.n != 1 {
        return 3
    }

    if sizeof Many<Guard> != 1 || sizeof Moving<Mover> != 2 || sizeof Own<Guard> != 1 {
        return 4
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=CC --allow-empty --implicit-check-not=error
// RUN: %t.exe | %FileCheck %s
// CC-NOT: error
// Both instances give the order of a plain record holding the same fields.
// CHECK: zero-sized
// CHECK-NEXT: build: pgtr
// CHECK-NEXT: copy: PcR
// CHECK-NEXT: assign: qPdcsR
// CHECK-NEXT: drop: sdqsdq
// CHECK-NEXT: literal: pgr
// CHECK-NEXT: drop: sdq
// CHECK-NEXT: outer: pgtrg
// CHECK-NEXT: outer copy: PcRc
// CHECK-NEXT: drop: dsdqdsdq
// CHECK-NEXT: array: pgtrpgtr
// CHECK-NEXT: drop: sdqsdq
// CHECK-NEXT: many: ggg
// CHECK-NEXT: many copy: ccc
// CHECK-NEXT: drop: dddddd
// CHECK-NEXT: own: pgo
// CHECK-NEXT: drop: Odq
// CHECK-NEXT: deep: g
// CHECK-NEXT: drop: d
// CHECK-NEXT: sized
// CHECK-NEXT: build: pgtr
// CHECK-NEXT: copy: PcR
// CHECK-NEXT: assign: qPdcsR
// CHECK-NEXT: drop: sdqsdq
// CHECK-NEXT: literal: pgr
// CHECK-NEXT: drop: sdq
// CHECK-NEXT: outer: pgtrg
// CHECK-NEXT: outer copy: PcRc
// CHECK-NEXT: drop: dsdqdsdq
// CHECK-NEXT: array: pgtrpgtr
// CHECK-NEXT: drop: sdqsdq
// CHECK-NEXT: many: ggg
// CHECK-NEXT: many copy: ccc
// CHECK-NEXT: drop: dddddd
// CHECK-NEXT: own: pgo
// CHECK-NEXT: drop: Odq
// CHECK-NEXT: deep: g
// CHECK-NEXT: drop: d
// CHECK-NEXT: make: pmr
// CHECK-NEXT: move: PvRsxq
// CHECK-NEXT: drop: sxq
