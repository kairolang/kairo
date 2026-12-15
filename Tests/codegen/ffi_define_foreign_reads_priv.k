ffi "c++" import "ffi_define_foreign_reads_priv.h"

pub class P {
    var a: i32
    pub fn P(self, a: i32) { self.a = a }
}

fn lib::Bag::get(const self, x: i32) -> i32 {
    var p = P(x)
    return p.a + self.n
}

fn lib::Bag::add(self, x: i32) -> i32 {
    var p = P(x)
    self.n += p.a
    return self.n
}

fn lib::Bag::op +(const self, x: i32) -> i32 {
    var p = P(x)
    return p.a * self.n
}

static fn lib::Bag::make(k: lib::Bag::Key) -> i32 {
    var p = P(k.k)
    return p.a
}

fn main() -> i32 {
    var b = lib::Bag()
    if b.get(1) != 4 { return 1 }
    if b.add(2) != 5 { return 2 }
    if b + 2 != 10 { return 3 }
    if lib::Bag::make(lib::Bag::Key{k: 7}) != 7 { return 4 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// A private member is reached by every function of its file, the ones that
// define a C++ class's methods included: methods, an operator, and a static
// whose signature names a type nested in the C++ class.
//
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
