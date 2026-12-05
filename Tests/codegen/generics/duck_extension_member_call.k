// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
//
// A member call on a receiver only the instance types (a `: type` body)
// reaches an extension member: `v.size()` on a `[u32]` from
// `self.dyn()->make()`, `.push(x)`, `.is_empty()` and `.size()` on a `[u32]`
// field read through a `<N: type>` pointer, and a method of a Kairo record's
// `extend` block. A receiver whose own class declares the name calls its own
// member, though an extension of `[T]` declares one too.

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
}

class Sized {
    pub fn size(const self) -> usize {
        return 99
    }
}

class <D: type> Base {
    fn Base(self) = default

    pub fn dyn(self) -> unsafe *D {
        return unsafe ((&self) as *D)
    }

    pub fn run(self) -> usize {
        var v = self.dyn()->make()
        return v.size()
    }

    pub fn own(self) -> usize {
        var s = self.dyn()->sized()
        return s.size()
    }

    pub fn doubled(self) -> i32 {
        return self.dyn()->pt.twice()
    }
}

class C derives Base<C> {
    pub var pt: Point = Point(21)

    fn C(self) = default

    pub fn make(self) -> [u32] {
        var out: [u32]
        out.push(1)
        out.push(2)
        out.push(3)
        return out
    }

    pub fn sized(self) -> Sized {
        return Sized()
    }
}

class Holder {
    pub var items: [u32]
}

fn <N: type> fill(n: unsafe *N, x: u32) -> usize {
    var was: bool = n->items.is_empty()
    n->items.push(x)
    n->items.push(x + 1)
    if was {
        return n->items.size()
    }

    return 0
}

fn main() -> i32 {
    var c = C()
    io::println(f"run {c.run()}")
    io::println(f"own {c.own()}")
    io::println(f"twice {c.doubled()}")
    var h = Holder()
    io::println(f"fill {fill(unsafe &h, 7)} last {h.items[1]}")
    return 0
}

// CHECK: run 3
// CHECK-NEXT: own 99
// CHECK-NEXT: twice 42
// CHECK-NEXT: fill 2 last 8
