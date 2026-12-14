// A zero-sized class field with a constructor, copy, move or destructor
// lives like any other member of its record: built in field order after
// the bases, destroyed in reverse after the record's own destructor body,
// copied, moved and assigned once per record copy, move and assignment.
// A zero-sized field with no lifecycle leaves the record trivial.

import std::io::println

var log: string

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
        note('g')
    }

    @copy fn Guard(self, const other: Self) {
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

struct Rec { var a: Pre; var g: Guard; var n: u8 = tick('t'); var b: Post }

struct Moving { var a: Pre; var m: Mover; var b: Post }

struct Outer { var r: Rec; var g: Guard }

struct Many { var gs: [Guard; 3]; var y: u8 }

class Base {
    var v: u8 = 0

    fn Base(self) {
        note('B')
    }

    fn op finally(self) {
        note('b')
    }
}

class Derived derives Base {
    var g: Guard
    var w: u8 = 0
}

// written by the user: the record's own constructor and destructor run
// after its members are built and before they are destroyed
class Own {
    var a: Pre
    var g: Guard

    fn Own(self) {
        note('o')
    }

    fn op finally(self) {
        note('O')
    }
}

struct Marker { }

struct Trivial { var x: u32; var m: Marker; var y: u32 }

fn take(m: Moving) -> u8 = m.b.v

fn make() -> Moving = Moving {}

fn main() -> i32 {
    {
        var r = Rec {}
        flush("build")
        var s = r
        flush("copy")
        s = r
        flush("assign")
    }
    flush("drop")

    {
        var r = Rec { n: 3 }
        flush("literal")
    }
    flush("drop")

    {
        var m = make()
        flush("make")
        var k = take(m)
        flush("move")
    }
    flush("drop")

    {
        var o = Outer {}
        flush("outer")
        var p = o
        flush("outer copy")
    }
    flush("drop")

    {
        var rs: [Rec; 2] = [Rec {}, Rec {}]
        flush("array")
    }
    flush("drop")

    {
        var m = Many { y: 1 }
        flush("many")
        var n = m
        flush("many copy")
    }
    flush("drop")

    {
        var d = Derived()
        flush("derived")
    }
    flush("drop")

    {
        var o = Own()
        flush("own")
    }
    flush("drop")

    if sizeof Trivial != 8 || offsetof Trivial.y != 4 {
        return 1
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=CC --allow-empty --implicit-check-not=error
// RUN: %t.exe | %FileCheck %s
// CC-NOT: error
// Members in field order, the field default in its place, destroyed in
// reverse; a copy and an assignment act once per member, in field order.
// CHECK: build: pgtr
// CHECK-NEXT: copy: PcR
// CHECK-NEXT: assign: qPdcsR
// CHECK-NEXT: drop: sdqsdq
// CHECK-NEXT: literal: pgr
// CHECK-NEXT: drop: sdq
// CHECK-NEXT: make: pmr
// CHECK-NEXT: move: PvRsxq
// CHECK-NEXT: drop: sxq
// CHECK-NEXT: outer: pgtrg
// CHECK-NEXT: outer copy: PcRc
// CHECK-NEXT: drop: dsdqdsdq
// CHECK-NEXT: array: pgtrpgtr
// CHECK-NEXT: drop: sdqsdq
// CHECK-NEXT: many: ggg
// CHECK-NEXT: many copy: ccc
// CHECK-NEXT: drop: dddddd
// CHECK-NEXT: derived: Bg
// CHECK-NEXT: drop: db
// CHECK-NEXT: own: pgo
// CHECK-NEXT: drop: Odq
