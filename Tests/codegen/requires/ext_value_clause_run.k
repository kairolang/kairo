// A value predicate in an extension's `requires` clause selects. A member of
// the block exists only where the predicate holds, so a block with the
// opposite clause, another overload or a constructor of the cast's target
// takes its place.

import self::inputs::ext_value_clause_run_lib::*
import std::io::println

struct <T> Box {
    var v: T
}

extend <T> Box<T> requires sizeof T > 4 {
    pub fn size_name(const self) -> string {
        return "wide"
    }

    pub fn only_wide(const self) -> i32 {
        return 1
    }

    pub fn <U> pick(const self, u: U) -> U {
        return u
    }
}

extend <T> Box<T> requires sizeof T <= 4 {
    pub fn size_name(const self) -> string {
        return "narrow"
    }
}

extend <T> Box<T> {
    pub fn tag(const self, x: i64) -> string {
        return "any"
    }
}

extend <T> Box<T> requires __builtin_is_same<T, u8>() {
    pub fn tag(const self, x: i32) -> string {
        return "byte"
    }
}

eval fn wide_enough(n: usize) -> bool {
    return n > 4
}

extend <T> Box<T> requires wide_enough(sizeof T) {
    pub fn evaled(const self) -> i32 {
        return 9
    }
}

// decided by the instance of the generic caller
fn <T> ask(b: Box<T>) -> i32 {
    return b.only_wide()
}

// Bytes are text through string's own constructor, any other element is a
// list.
struct <T> Bag {
    var v: [T]
}

extend <T> Bag<T> {
    @implicit pub fn op as (const self) -> [const T;] {
        return self.v as [const T;]
    }
}

extend <T> Bag<T> impl ToString requires !__builtin_is_same<T, u8>() {
    pub fn op as (const self) -> string {
        return "numbers"
    }
}

fn <T impl ToString> show(x: T) -> string {
    return x as string
}

interface Named {
    fn name(const self) -> string
}

struct <T> Tag {
    var v: T
}

extend <T> Tag<T> impl Named requires sizeof T > 4 {
    pub fn name(const self) -> string {
        return "big tag"
    }
}

extend <T> Tag<T> impl Named requires sizeof T <= 4 {
    pub fn name(const self) -> string {
        return "small tag"
    }
}

fn <T impl Named> named(x: T) -> string {
    return x.name()
}

class <T> Base {
    pub var v: T
}

extend <T> Base<T> requires sizeof T > 4 {
    pub fn based(const self) -> i32 {
        return 8
    }
}

class <T> Derived derives Base<T> { }

extend <T> Base<T> requires sizeof T > 100 {
    pub fn copy(const self) -> Base<T> {
        println("base copy")
        return Base<T>{}
    }
}

extend <T> [const T;] requires __builtin_is_same<T, u8>() {
    pub fn kind(const self) -> string {
        return "bytes"
    }
}

extend <T> [const T;] requires !__builtin_is_same<T, u8>() {
    pub fn kind(const self) -> string {
        return "items"
    }
}

extend <T> [T] requires sizeof T > 4 {
    pub fn long_list(const self) -> string {
        return "long list"
    }
}

// no `copy` of the block's on a narrow one: the value is copied as ever
struct <T> Cp {
    var v: T
}

extend <T> Cp<T> requires sizeof T > 100 {
    pub fn copy(const self) -> Cp<T> {
        println("wide copy")
        return Cp<T> { v: self.v }
    }
}

// the copy of the block that holds, else the implicit one
struct <T> Two {
    var v: T
}

extend <T> Two<T> requires sizeof T > 4 {
    pub fn copy(const self) -> Two<T> {
        println("deep copy")
        return Two<T> { v: self.v }
    }
}

extend <T> Two<T> requires sizeof T > 100 {
    pub fn copy(const self) -> Two<T> {
        println("huge copy")
        return Two<T> { v: self.v }
    }
}

fn <T impl Copyable> dup(const x: T) -> T {
    return x.copy()
}

fn main() -> i32 {
    var a = Box<i32> { v: 1 }
    var b = Box<i64> { v: 1 }
    var c = Box<u8> { v: 1 }
    println(a.size_name())
    println(b.size_name())
    println(b.only_wide() as string)
    println(ask(b) as string)
    println(b.pick<i32>(7) as string)
    println(b.pick(8) as string)
    println(b.evaled() as string)
    println(a.tag(1))
    println(c.tag(1 as i32))

    var x = Bag<u8> { v: [65 as u8, 66] }
    var y = Bag<i32> { v: [65, 66] }
    println(x as string)
    println(y as string)
    println(show(y))

    println(named(Tag<i32> { v: 1 }))
    println(named(Tag<i64> { v: 1 }))

    var d = Derived<i64>{}
    println(d.based() as string)

    var bl:  [u8]         = [65]
    var bs:  [const u8;]  = bl
    var il:  [i64]        = [1]
    var is_: [const i64;] = il
    println(bs.kind())
    println(is_.kind())
    println(il.long_list())

    println(Far<i64> { v: 1 }.reach())
    println(Far<i32> { v: 1 }.reach())
    println(dup(Cp<i32> { v: 1 }).v as string)
    var cp = Cp<i32> { v: 2 }
    println(cp.copy().v as string)
    println(dup(Two<i64> { v: 3 }).v as string)
    println(dup(Two<i32> { v: 4 }).v as string)

    var dc = Derived<i32>{}
    dc.v = 5
    println(dc.copy().v as string)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK: narrow
// CHECK-NEXT: wide
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 7
// CHECK-NEXT: 8
// CHECK-NEXT: 9
// CHECK-NEXT: any
// CHECK-NEXT: byte
// CHECK-NEXT: AB
// CHECK-NEXT: numbers
// CHECK-NEXT: numbers
// CHECK-NEXT: small tag
// CHECK-NEXT: big tag
// CHECK-NEXT: 8
// CHECK-NEXT: bytes
// CHECK-NEXT: items
// CHECK-NEXT: long list
// CHECK-NEXT: far
// CHECK-NEXT: near
// CHECK-NEXT: 1
// CHECK-NEXT: 2
// CHECK-NEXT: deep copy
// CHECK-NEXT: 3
// CHECK-NEXT: 4
// CHECK-NEXT: 5
