// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
//
// A mixin body calls an extension method on a value it got from `self.dyn()`:
// a local initialised from a derived-class method, the call chained straight
// on the result, and a pointer to the receiver. The receiver is a Kairo class,
// a `[u32]`, a `string` and a `[T]` extended generically; each call reaches
// the extension as it does when the local is written with its type.

import std::io

class Point {
    pub var x: i32 = 0

    fn Point(self, x: i32) {
        self.x = x
    }
}

extend Point {
    pub fn twice(const self) -> i32 {
        return self.x * 2
    }

    pub fn bump(self) {
        self.x += 1
    }
}

extend [u32] {
    pub fn total(const self) -> u32 {
        var t: u32 = 0
        for v in self {
            t += v
        }

        return t
    }
}

extend <T> [T] {
    pub fn doubled_size(const self) -> usize {
        return self.size() * 2
    }
}

extend string {
    pub fn shifted(const self) -> usize {
        return self.size() + 100
    }
}

class <T: type> Mix {
    fn Mix(self) = default

    pub fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    pub fn sum(self) -> u32 {
        var v = self.dyn()->vals()
        return v.total()
    }

    pub fn inferred(self) -> usize {
        var v = self.dyn()->vals()
        return v.doubled_size()
    }

    pub fn text(self) -> usize {
        var s = self.dyn()->name()
        return s.shifted()
    }

    pub fn local(self) -> i32 {
        var p = self.dyn()->pp()
        p.bump()
        return p.twice()
    }

    pub fn through_pointer(self) -> i32 {
        var p = self.dyn()->ptr()
        return p->twice()
    }

    pub fn chained(self) -> i32 {
        return self.dyn()->get().twice()
    }

    pub fn field(self) -> i32 {
        return self.dyn()->bx.twice()
    }

    pub fn typed(self) -> i32 {
        var p: Point = self.dyn()->get()
        return p.twice()
    }
}

class C derives Mix<C> {
    pub var bx: Point = Point(4)

    fn C(self) = default

    pub fn get(self) -> Point {
        return Point(5)
    }

    pub fn pp(self) -> Point {
        return Point(6)
    }

    pub fn ptr(self) -> *Point {
        return &self.bx
    }

    pub fn name(self) -> string {
        return "hello"
    }

    pub fn vals(self) -> [u32] {
        var o: [u32]
        o.push(1)
        o.push(2)
        return o
    }
}

fn main() -> i32 {
    var c = C()
    io::println(f"sum {c.sum()} inferred {c.inferred()} text {c.text()}")
    io::println(f"local {c.local()} ptr {c.through_pointer()}")
    io::println(f"chained {c.chained()} field {c.field()} typed {c.typed()}")
    return 0
}

// CHECK: sum 3 inferred 4 text 105
// CHECK-NEXT: local 14 ptr 8
// CHECK-NEXT: chained 10 field 8 typed 10
