// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
//
// A bounded mixin (`derives` plus an interface) calls an extension method on a
// value typed through `self.dyn()`: a local, a chained call and a `[T]` whose
// generic extension infers its element type. The bound grants `get` and `vals`;
// the extension is found through the type those return.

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

extend <T> [T] {
    pub fn doubled_size(const self) -> usize {
        return self.size() * 2
    }
}

interface Getter {
    fn get(const self) -> Point
    fn vals(const self) -> [u32]
}

class <X derives Mix<X> impl Getter> Mix {
    fn dyn(self) -> *X {
        return &self as *X
    }

    pub fn local(self) -> i32 {
        var b = self.dyn()->get()
        return b.twice()
    }

    pub fn chained(self) -> i32 {
        return self.dyn()->get().twice()
    }

    pub fn inferred(self) -> usize {
        var v = self.dyn()->vals()
        return v.doubled_size()
    }
}

class N derives Mix<N> impl Getter {
    fn get(const self) -> Point {
        return Point(7)
    }

    fn vals(const self) -> [u32] {
        var o: [u32]
        o.push(1)
        return o
    }
}

fn main() -> i32 {
    var n = N()
    io::println(f"{n.local()} {n.chained()} {n.inferred()}")
    return 0
}

// CHECK: 14 14 2
