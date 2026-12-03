// A type that cannot be destroyed is held through a pointer, a `const`
// parameter or an `@inout` one. A class may derive a C++ base whose
// destructor is protected: its own destructor calls the base's. None of it
// is an error, here or in the backend.

ffi "c++" import "undestroyable_values.h"

class Pin {
    pub var n: i32 = 0
    fn Pin(self) { }
    fn op finally(self) = delete
}

class Derived derives ProtDtor {
    pub var k: i32 = 0
    fn Derived(self) { }
}

class Holds {
    pub var p: *Pin? = null
    pub var d: *DelDtor? = null
    fn Holds(self) { }
}

fn reads(const p: Pin) -> i32 {
    return p.n
}

fn bumps(@inout p: Pin) {
    p.n += 1
}

fn uses(q: *Pin) -> i32 {
    var dv = Derived()
    var h  = Holds()
    h.p = q
    return reads(*q) + dv.k
}

fn main() { }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -c -o %t.o
