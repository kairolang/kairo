// A field default of a generic record reads the fields declared before it, as
// a non-generic record's does (structures.mdx, "A field's default may read
// fields declared before it"): two fields, a field whose own default reads
// another, a field of the parameter's type, a field of a move-only one, and an
// extension method called on a field, which takes its address.

import std::io::println

fn trace() -> *i32 {
    static n: i32 = 0
    return &n
}

fn note(d: i32) {
    var *log = trace()
    *log = *log * 10 + d
}

fn stamp(d: i32) -> i32 {
    note(d)
    return d
}

// Move-only: one 9 in the trace for each value destroyed.
class Own {
    pub var v: i32
    fn Own(self, v: i32) {
        self.v = v
    }

    @move fn Own(self, o: Self) {
        self.v = o.v
        o.v    = 0
    }

    fn op finally(self) {
        if self.v != 0 {
            note(9)
        }
    }
}

class <T> Chain {
    pub static base: i32      = 100
    pub var    a:    i32      = stamp(1)
    pub var    b:    i32      = a + stamp(2) // reads a field
    pub var    c:    i32      = a * 10 + b   // two fields, and b's default reads a
    pub var    d:    i32      = base + c     // a static and a field
    pub var    arr:  [i32; 2] = [a, b + 1]   // one read in each element
    pub var    last: i32      = arr[1]
}

class <T impl Default> Typed {
    pub var t:    T      = T::make_default()
    pub var u:    T      = t
    pub var name: string = "hey"
    pub var loud: string = name.copy() + "!"
    pub var own:  Own    = Own(4)
    pub var held: i32    = own.v + 1
    pub var opt:  i32?   = held
    pub var got:  i32    = opt ?? 0
}

// The constructor's body runs after every default.
class <T> Ctor {
    pub var a: i32 = 1
    pub var b: i32 = a + 1
    pub fn Ctor(self, a: i32) {
        self.a = a
    }
}

class <T> Base {
    pub var x: i32
    pub var y: i32 = 5
    pub var z: i32 = y + 1
    pub fn Base(self, x: i32) {
        self.x = x
    }
}

class <T> Derived derives Base<T> {
    pub var p: i32 = 7
    pub var q: i32 = p * 2
    pub fn Derived(self, x: i32) {
        Base<T>::Base(self, x)
    }
}

// A method called on the field read takes its address, in any record.
class Plain {
    pub var name: string = "abc"
    pub var loud: string = name.copy() + "!"
}

struct <T> Lit {
    var a: i32 = 1
    var b: i32 = a + 1
    var c: i32 = b * 10
}

fn main() -> i32 {
    var c = Chain<i64>()
    println(
        f"{c.a} {c.b} {c.c} {c.d} {c.arr[0]} {c.arr[1]} {c.last} trace {*trace()}",
    )

    *trace() = 0
    if true {
        var t = Typed<i64>()
        println(f"{t.t} {t.u} {t.name} {t.loud} {t.own.v} {t.held} {t.got}")
    }

    println(f"dropped {*trace()}")

    var k = Ctor<i64>(7)
    println(f"{k.a} {k.b}")

    var d = Derived<i64>(3)
    println(f"{d.x} {d.y} {d.z} {d.p} {d.q}")

    var l = Lit<i64>{}
    var m = Lit<i64> { a: 5 }
    var n = Lit<i64> { b: 8 }
    println(f"{l.a} {l.b} {l.c} / {m.a} {m.b} {m.c} / {n.a} {n.b} {n.c}")

    var p = Plain()
    println(f"{p.name} {p.loud}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines

// CHECK:      1 3 13 113 1 4 4 trace 12
// CHECK-NEXT: 0 0 hey hey! 4 5 5
// CHECK-NEXT: dropped 9
// CHECK-NEXT: 7 2
// CHECK-NEXT: 3 5 6 7 14
// CHECK-NEXT: 1 2 20 / 5 6 60 / 1 8 80
// CHECK-NEXT: abc abc!
