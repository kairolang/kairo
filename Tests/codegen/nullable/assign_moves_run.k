// A temporary assigned to a `T?` moves once, as it does assigned to a `T`,
// and the value it replaces is destroyed once, after the new one is built.
// Every value that may name existing storage is assigned as before. Each line
// is "<case> moves <n> drops <n>": moves made by the statement, drops of a
// live value by it.

import std::io::println

var moves: i32 = 0
var drops: i32 = 0

class T3 {
    pub var v: i32
    fn T3(self, v: i32) {
        self.v = v
    }

    @move fn T3(self, other: Self) {
        moves += 1
        self.v  = other.v
        other.v = 0
    }

    fn op finally(self) {
        if self.v != 0 {
            drops += 1
        }
    }
}

// Zero-sized, with transfer code of its own.
class Zed {
    fn Zed(self) { }
    @move fn Zed(self, other: Self) {
        moves += 1
    }
}

class Holder {
    pub var slot: T3? = null
    fn Holder(self) { }
    fn refill(self, v: i32) {
        self.slot = T3(v)
    }
}

fn make(v: i32) -> T3 {
    return T3(v)
}

fn pass(@move x: T3) -> T3 {
    return T3(x.v + 100)
}

fn fill(@inout slot: T3?, f: fn() -> T3) {
    slot = f()
}

fn say(const tag: string) {
    println(f"{tag} moves {moves} drops {drops}")
    moves = 0
    drops = 0
}

fn value_of(const x: T3?) -> i32 {
    if x? {
        return x.v
    }

    return -1
}

fn places() {
    var h = Holder()
    h.slot = make(1)
    say("field-first")
    h.refill(2)
    say("self-field")
    var *p = &h.slot
    *p = make(3)
    say("deref")
    println(f"held {value_of(h.slot)}")

    var a: T3? = null
    fill(&a, fn () -> T3 { return T3(4) })
    fill(&a, fn () -> T3 { return T3(5) })
    say("fn-value")
    println(f"held {value_of(a)}")

    a = if value_of(a) > 0 => make(6) else => make(7)
    say("if-arms")
    println(f"held {value_of(a)}")
}

fn own_payload() {
    var a: T3? = T3(1)
    moves = 0
    a = pass(unwrap!(a))
    println(f"own payload held {value_of(a)}")
    moves = 0
    drops = 0
}

class <T> Box {
    pub var item: T? = null
    fn Box(self) { }
    fn set(self, f: fn() -> T) {
        self.item = f()
    }
}

fn generic() {
    moves = 0
    drops = 0
    var b = Box<T3>()
    b.set(fn () -> T3 { return T3(8) })
    b.set(fn () -> T3 { return T3(9) })
    say("generic-body")
    println(f"held {value_of(b.item)}")
}

fn others() {
    moves = 0
    drops = 0
    var a: T3? = T3(1)
    var b: T3? = T3(2)
    say("init")
    a = b
    say("from-nullable")
    println(f"held {value_of(a)}")
    a = null
    say("to-null")
    println(f"held {value_of(a)}")

    var x = T3(5)
    x = T3(6)
    say("plain-T")

    var z: Zed? = null
    z = Zed()
    z = Zed()
    println(f"zero-sized moves {moves}")
    moves = 0
}

// The new value is built first, then the old one is destroyed.
class Logged {
    pub var n: i32
    fn Logged(self, n: i32) {
        println(f"build {n}")
        self.n = n
    }

    @move fn Logged(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        if self.n != 0 {
            println(f"destroy {self.n}")
        }
    }
}

fn logged(n: i32) -> Logged {
    return Logged(n)
}

fn order() {
    var a: Logged? = logged(1)
    a = logged(2)
    println("assigned")
}

// A right side that panics leaves the place as it was.
struct Oops {
    var code: i32
}

fn boom(v: i32) panic(Oops) -> T3 {
    if v < 0 {
        panic Oops { code: v }
    }

    return T3(v)
}

fn reassign(@inout a: T3?, v: i32) panic(Oops) {
    a = boom(v)
}

fn panics() {
    moves = 0
    drops = 0
    var a: T3? = T3(1)
    try {
        a = boom(-1)
    } catch e: Oops {
        println(f"caught {e.code} held {value_of(a)}")
    }

    try {
        reassign(&a, -2)
    } catch e: Oops {
        println(f"caught {e.code} held {value_of(a)}")
    }

    try {
        reassign(&a, 7)
    } catch e: Oops {
        println(f"caught {e.code}")
    }

    println(f"then held {value_of(a)}")
}

// A payload with a destructor cannot take the niche form, so these two count
// no moves: the value is what a niche-filled place must hold afterwards.
enum Color {
    Red,
    Green,
}

fn green() -> Color {
    return Color::Green
}

fn address(p: *i32) -> *i32 {
    return p
}

fn niche() {
    var x: i32   = 5
    var p: *i32? = null
    p = address(&x)
    if p? {
        println(f"niche pointer {*p}")
    }

    var c: Color? = null
    c = green()
    println(f"niche enum {c == Color::Green}")
}

fn main() -> i32 {
    var a: T3? = null
    a = T3(1)
    say("null-to-value")
    a = T3(2)
    say("value-to-value")
    a = make(3)
    say("from-call")

    places()
    own_payload()
    generic()
    others()
    order()
    panics()
    niche()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      null-to-value moves 1 drops 0
// CHECK-NEXT: value-to-value moves 1 drops 1
// CHECK-NEXT: from-call moves 1 drops 1
// CHECK-NEXT: field-first moves 1 drops 0
// CHECK-NEXT: self-field moves 1 drops 1
// CHECK-NEXT: deref moves 1 drops 1
// CHECK-NEXT: held 3
// CHECK-NEXT: fn-value moves 2 drops 1
// CHECK-NEXT: held 5
// CHECK-NEXT: if-arms moves 1 drops 1
// CHECK-NEXT: held 6
// CHECK-NEXT: own payload held 101
// CHECK-NEXT: generic-body moves 2 drops 1
// CHECK-NEXT: held 9
// CHECK-NEXT: init moves 2 drops 0
// CHECK-NEXT: from-nullable moves 1 drops 1
// CHECK-NEXT: held 2
// CHECK-NEXT: to-null moves 0 drops 1
// CHECK-NEXT: held -1
// CHECK-NEXT: plain-T moves 1 drops 1
// CHECK-NEXT: zero-sized moves 2
// CHECK-NEXT: build 1
// CHECK-NEXT: build 2
// CHECK-NEXT: destroy 1
// CHECK-NEXT: assigned
// CHECK-NEXT: destroy 2
// CHECK-NEXT: caught -1 held 1
// CHECK-NEXT: caught -2 held 1
// CHECK-NEXT: then held 7
// CHECK-NEXT: niche pointer 5
// CHECK-NEXT: niche enum true
