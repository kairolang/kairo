// The name a tuple's element prints with its address is the tuple's own. A type
// that is private to its class, alone or inside the element's type, has none
// that code outside the class can use, printed or not, and what a list, a field
// or a generic body prints does not depend on the tuples of the program

import std::io::println

class Outer {
    priv class Hid {
        pub var n: i32 = 1
    }

    priv enum Pay {
        A
        C { r: i32 }
    }

    priv enum Plain {
        P
        Q
    }

    prot class Low {
        pub var n: i32 = 1
    }

    priv struct Hs {
        var n: i32
    }

    fn Outer(self) { }

    // f"{t}" is what each of these says; the second tuple is never printed
    pub fn class_(self) -> string {
        var t = (Outer::Hid(), 1)
        var u = (Outer::Hid(), true)
        return f"{t}|{u.1}"
    }

    pub fn pointer(self) -> string {
        var h = Outer::Hid()
        var t = (&h, 1)
        var u = (&h, true)
        return f"{t}|{u.1}"
    }

    priv fn split(self) -> (Outer::Hs, i32) = (Outer::Hs { n: 4 }, 2)

    pub fn struct_(self) -> string {
        var (a, b) = self.split()
        return f"{self.split()}|{a.n + b}"
    }

    pub fn function(self) -> string {
        var f: fn(Outer::Plain) -> i32 = fn (e: Outer::Plain) -> i32 { return 1 }
        var t                          = (f, 1)
        var u                          = (f, true)
        return f"{t}|{u.1}"
    }

    pub fn payload(self) -> string {
        var t = (Outer::Pay::A, Outer::Plain::Q)
        var u = (Outer::Pay::C { r: 1 }, true)
        return f"{t}|{u.1}"
    }

    pub fn inside(self) -> string {
        var t = ([Outer::Hid()], (Outer::Low(), 2))
        var u = (([Outer::Hid()], true), 1)
        return f"{t}|{u.1}"
    }
}

type Cb = fn(i32)

struct Alias {
    var f: Cb
}

struct Size {
    var p: *usize
}

class Bare {
    pub var v: i32 = 1
}

class Lone {
    pub var v: i32 = 1
}

class Other {
    pub var v: i32 = 1
}

enum Shape {
    Dot
    Round {
        r: i32
    }
}

type Same = Bare
type Only = Other

struct Maybe {
    var a: Bare?
    var b: [Bare?; 2]
    var c: [Bare; 1]?
    var d: *Bare?
}

struct Alone {
    var a: Lone?
    var b: [Lone?; 2]
    var c: (Lone?, i32)?
    var d: Shape?
}

struct Names {
    var a: Same
    var b: Same?
    var c: Only
}

struct Calls {
    var f: fn(i32)
    var g: fn(string) -> i32
}

fn act(n: i32) { }

fn len(s: string) -> i32 = 1

fn <T> text(const x: T) -> string {
    return f"{x}"
}

fn unused(z: *isize) -> i32 {
    var t                 = (z, 1)
    var u: (fn(i32), i32) = (act, 1)
    return t.1 + u.1
}

fn main() -> i32 {
    var o = Outer()
    println(o.class_())
    println(o.pointer())
    println(o.struct_())
    println(o.function())
    println(o.payload())
    println(o.inside())

    var i: i64    = 1
    var z: isize  = 1
    var l: [*i64] = [&i]
    println(f"{l}|{unused(&z)}")
    println(f"{(&i, 1)}|{(&z, 1)}")

    var calls = Calls { f: act, g: len }
    println(text(calls))
    var fs: [fn(i32)] = [act]
    println(f"{fs}|{(act, 1)}")
    println(text(Alias { f: act }))

    // `usize` and `u64` are one type to C++ on a 64-bit target; no tuple here
    // holds the other one
    var u:  u64    = 1
    var us: usize  = 1
    var lu: [*u64] = [&u]
    println(f"{lu}|{(&us, 1)}")
    println(text(Size { p: &us }))

    // a `T?` field is its value, under the value's name, which no list or
    // other hole here has for a Lone
    var bare: Bare
    var list: [Bare] = [Bare()]
    println(
        f"{Maybe { a: Bare(), b: [Bare(), null], c: [Bare()], d: &bare }}|{list}",
    )

    println(
        f"{Alone { a: Lone(), b: [Lone(), null], c: (Lone(), 2), d: Shape::Round { r: 1 } }}",
    )

    println(f"{Alone { a: null, b: [null, null], c: null, d: null }}")
    println(f"{Names { a: Bare(), b: Bare(), c: Other() }}")

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
//      CHECK: {{^}}({{[A-Za-z:]+}} @ 0x{{[0-9a-f]+}}, 1)|true{{$}}
// CHECK-NEXT: {{^}}({{[A-Za-z:]+}} @ 0x{{[0-9a-f]+}}, 1)|true{{$}}
// CHECK-NEXT: {{^}}(Hs { n: 4 }, 2)|6{{$}}
// CHECK-NEXT: {{^}}({{[^@]+}} @ 0x{{[0-9a-f]+}}, 1)|true{{$}}
// CHECK-NEXT: {{^}}({{[A-Za-z:]+}}::A @ 0x{{[0-9a-f]+}}, Plain::Q)|true{{$}}
// CHECK-NEXT: {{^}}([{{[A-Za-z:]+}} @ 0x{{[0-9a-f]+}}], ({{[A-Za-z:]+}} @ 0x{{[0-9a-f]+}}, 2))|1{{$}}
// CHECK-NEXT: {{^}}[i64 @ 0x{{[0-9a-f]+}}]|2{{$}}
// CHECK-NEXT: {{^}}({{i64|value}} @ 0x{{[0-9a-f]+}}, 1)|({{isize|value}} @ 0x{{[0-9a-f]+}}, 1){{$}}
// CHECK-NEXT: {{^}}Calls { f: fn(i32) @ 0x{{[0-9a-f]+}}, g: fn(string) -> i32 @ 0x{{[0-9a-f]+}} }{{$}}
// CHECK-NEXT: {{^}}[fn(i32) @ 0x{{[0-9a-f]+}}]|(unsafe fn(i32) @ 0x{{[0-9a-f]+}}, 1){{$}}
// CHECK-NEXT: {{^}}Alias { f: {{Cb|fn\(i32\)}} @ 0x{{[0-9a-f]+}} }{{$}}
// CHECK-NEXT: {{^}}[u64 @ 0x{{[0-9a-f]+}}]|(usize @ 0x{{[0-9a-f]+}}, 1){{$}}
// CHECK-NEXT: {{^}}Size { p: usize @ 0x{{[0-9a-f]+}} }{{$}}
// CHECK-NEXT: {{^}}Maybe { a: Bare @ 0x{{[0-9a-f]+}}, b: [Bare @ 0x{{[0-9a-f]+}}, null], c: [Bare @ 0x{{[0-9a-f]+}}], d: Bare @ 0x{{[0-9a-f]+}} }|[Bare @ 0x{{[0-9a-f]+}}]{{$}}
// CHECK-NEXT: {{^}}Alone { a: Lone @ 0x{{[0-9a-f]+}}, b: [Lone @ 0x{{[0-9a-f]+}}, null], c: (Lone @ 0x{{[0-9a-f]+}}, 2), d: Shape::Round @ 0x{{[0-9a-f]+}} }{{$}}
// CHECK-NEXT: {{^}}Alone { a: null, b: [null, null], c: null, d: null }{{$}}
// CHECK-NEXT: {{^}}Names { a: Bare @ 0x{{[0-9a-f]+}}, b: Bare @ 0x{{[0-9a-f]+}}, c: {{Only|Other}} @ 0x{{[0-9a-f]+}} }{{$}}
//  CHECK-NOT: {{.}}
