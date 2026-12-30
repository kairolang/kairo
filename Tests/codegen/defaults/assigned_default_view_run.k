// A variable declared before the value it is given is known, of a type whose
// default keeps a view of a temporary: every path assigns it before it is read,
// so no path meets the view.
import std::io::println

fn mk() -> string {
    var n = 1
    return f"  a text long enough for the heap {n}  "
}

class Kept {
    pub var s: string

    fn Kept(self, s: string = mk().trim()) {
        self.s = s
    }
}

class H {
    pub var k: Kept
}

fn make(s: string) -> H {
    return H { k: Kept(s) }
}

fn pick(b: bool) -> H {
    var x: H
    if b {
        x = make("yes")
    } else {
        x = make("no")
    }

    return x
}

fn early(b: bool) -> string {
    var x: H
    if b {
        return "early"
    }

    x = make("late")
    return x.k.s.copy()
}

fn main() -> i32 {
    var x: H
    x = H { k: Kept("x") }
    println(f"[{x.k.s}]")
    println(f"{pick(true).k.s} {pick(false).k.s} {early(true)} {early(false)}")
    for var i = 0; i < 2; ++i {
        var y: H
        y = make(f"a round with text for the heap {i}")
        println(y.k.s)
    }

    var z: H
    while true {
        z = make("loop")
        break
    }

    var f = fn ()|*z| -> usize { return z->k.s.size() }
    println(f"{z.k.s} {f()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.o0.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.o0.exe --cache-dir %t.d
// RUN: %t.o0.exe | %FileCheck %s
// RUN: %kairo %s -w -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: [x]
// CHECK-NEXT: yes no early late
// CHECK-NEXT: a round with text for the heap 0
// CHECK-NEXT: a round with text for the heap 1
// CHECK-NEXT: loop 4
