// A function that may panic copies a `const` parameter of a class type it
// returns or panics with, and so does a closure, whether the parameter is its
// own or one it captures. The caller's object keeps its value, and every
// object built is ended once
import std::io

struct Bad {
    var n: i32
}

static live: i32 = 0

class Counted {
    pub var id: i32
    pub fn Counted(self, id: i32) {
        self.id = id
        live += 1
    }

    @copy
    pub fn Counted(self, const other: Self) {
        self.id = other.id
        live += 1
    }

    fn op finally(self) {
        live -= 1
    }
}

fn returned(const x: Counted, bad: bool) panic(Bad) -> Counted {
    if bad {
        panic Bad { n: 1 }
    }

    return x
}

fn raised(const x: Counted) panic(Counted) -> i32 {
    panic x
}

fn own(const v: Counted) -> i32 {
    var g = fn (const x: Counted) panic(Bad) -> Counted { return x }
    var a = try g(v) catch => Counted(0)
    return a.id + v.id
}

fn <T> captured(const x: T, other: T) -> T {
    var g = fn () panic(Bad) -> T { return x }
    return try g() catch => other
}

fn run() {
    var s = Counted(3)
    var a = try returned(s, false) catch => Counted(0)
    var b = try returned(s, true) catch => Counted(1)
    io::println(f"returned {s.id} {a.id} {b.id}")

    try {
        raised(s)
    } catch e: Counted {
        io::println(f"raised {e.id} {s.id}")
    }

    io::println(f"closure {own(s)} {captured(300 as u16, 1 as u16)}")
}

fn main() -> i32 {
    run()
    io::println(f"live {live}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      returned 3 3 1
// CHECK-NEXT: raised 3 3
// CHECK-NEXT: closure 6 300
// CHECK-NEXT: live 0
