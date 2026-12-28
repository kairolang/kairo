// A default that is a view of a temporary it makes is fine where nothing keeps
// it past the statement: the argument is always passed, the object ends with
// the statement, the function copies or only reads it, or the default owns its
// bytes or is a literal. A class with no constructor, or one derived from such
// a class, is fine when it is only ever built with the argument given.
import std::io::println

fn mk() -> string {
    var n = 1
    return f"  a text long enough for the heap {n}  "
}

class Passed {
    pub var s: string

    fn Passed(self, s: string = mk().trim()) {
        self.s = s
    }
}

class Copies {
    pub var s: string

    fn Copies(self, s: string = mk().trim()) {
        self.s = s.copy()
    }
}

class Owned {
    pub var s: string

    fn Owned(self, s: string = mk().trim().copy(), t: string = "lit") {
        self.s = s + t
    }
}

class Holds {
    pub var k: Passed
}

class Derived derives Passed {
    fn Derived(self) {
        Passed::Passed(self, "base")
    }
}

fn read(s: string = mk().trim()) -> usize {
    return s.size()
}

fn main() -> i32 {
    var p = Passed("given")
    var c = Copies()
    var o = Owned()
    var n = Passed().s.size()
    println(f"{p.s} {c.s} {o.s} {n} {read()}")
    var h = Holds { k: Passed("field") }
    var d = Derived()
    var a: [Holds; 2] = [Holds { k: Passed("one") }, Holds { k: Passed("two") }]
    println(f"{h.k.s} {d.s} {a[0].k.s} {a[1].k.s}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.o0.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.o0.exe --cache-dir %t.d
// RUN: %t.o0.exe | %FileCheck %s
// RUN: %kairo %s -w -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: given a text long enough for the heap 1 a text long enough for the heap 1lit 33 33
// CHECK-NEXT: field base one two
