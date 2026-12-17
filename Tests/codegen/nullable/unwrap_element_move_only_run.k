// `unwrap!(xs[i])` of an element whose payload cannot be copied is read where
// it is: through a pointer, in a local array, and written through. A payload
// that copies is unwrapped twice, and a nullable given a new value after its
// payload moved out is readable again.

import std::io

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) { self.id = id }
    @move fn Tracked(self, other: Self) { self.id = other.id; other.id = 0 }
}

class Bag {
    pub var slots: [Tracked?; 2]
    pub fn Bag(self) { self.slots = [Tracked(1), Tracked(2)] }
}

fn peek(const t: Tracked) -> i32 { return t.id }

fn read(p: *Bag) -> i32 {
    return peek(unwrap!(p->slots[1])) * 10 + unwrap!(p->slots[0]).id
}

fn write(p: *Bag) {
    unwrap!(p->slots[0]).id = 7
}

fn local_element() -> i32 {
    var a: [Tracked?; 2] = [Tracked(4), Tracked(5)]
    return peek(unwrap!(a[1])) * 10 + unwrap!(a[0]).id
}

fn copied_twice() -> i32 {
    var xs: [i32?; 2] = [3, 6]
    var a = unwrap!(xs[1])
    var b = unwrap!(xs[1])
    return a + b
}

fn reassigned() -> i32 {
    var x: Tracked? = Tracked(8)
    var y = unwrap!(x)
    x = Tracked(9)
    var z = unwrap!(x)
    return y.id + z.id
}

fn main() -> i32 {
    var b = Bag()
    io::println(f"pointer {read(&b)}")
    write(&b)
    io::println(f"written {read(&b)}")
    io::println(f"local {local_element()}")
    io::println(f"copied {copied_twice()}")
    io::println(f"reassigned {reassigned()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      pointer 21
// CHECK-NEXT: written 27
// CHECK-NEXT: local 54
// CHECK-NEXT: copied 12
// CHECK-NEXT: reassigned 17
