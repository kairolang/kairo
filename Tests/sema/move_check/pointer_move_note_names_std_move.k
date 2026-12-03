// The SC182E note for a move out through a pointer names Kairo's
// `std::move(...)` as the explicit hand-off, and that hand-off is accepted.

// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s

import std

class File {
    pub var fd: i32 = 0
    fn File(self, fd: i32) { self.fd = fd }
    @move fn File(self, other: Self) { self.fd = other.fd }
}

class Pair {
    pub var a: File = File(1)
}

fn take(p: *Pair) -> i32 {
    var a = p->a
    return a.fd
}

fn hand_off(p: *Pair) -> i32 {
    var d = std::move(p->a)
    return d.fd
}

// CHECK: error [SC373E]: cannot move a value of type 'File' out of 'p->a'
// CHECK: hand it off with 'std::move(...)'
// CHECK-NOT: SC373E
