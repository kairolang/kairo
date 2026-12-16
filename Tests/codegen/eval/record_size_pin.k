// A record's size read in a type reaches the backend as a number, so the file
// asserts it after the record. One whose size no type reads has no assert.
struct Pt {
    pub var a: i32
    pub var b: i32
}

struct Unread { pub var a: i64 }

struct Outer {
    pub struct In {
        pub var a: u16
    }

    pub var i: In
}

class <eval N: usize> Buf {
    fn Buf(self) { }
    fn size(const self) -> i32 {
        return N as i32
    }
}

fn main() -> i32 {
    var u = Unread { a: 1 }
    return Buf<sizeof Pt>().size() + Buf<alignof Outer::In>().size() + u.a as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --print-cxx %s | %FileCheck %s --implicit-check-not="static_assert(alignof("
// CHECK: static_assert(alignof({{[A-Za-z_0-9]*}}Pt{{[A-Za-z_0-9]*}}) == 4{{ *}}&& sizeof({{[A-Za-z_0-9]*}}Pt{{[A-Za-z_0-9]*}}) == 8
// CHECK: static_assert(alignof({{[A-Za-z_0-9]*}}In{{[A-Za-z_0-9]*}}) == 2{{ *}}&& sizeof({{[A-Za-z_0-9]*}}In{{[A-Za-z_0-9]*}}) == 2
