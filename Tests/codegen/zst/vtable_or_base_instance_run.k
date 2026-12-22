// An instance of a generic class with a virtual method or a base holds that
// part, so it takes storage even where its only field is zero-sized: the next
// field does not share its address, and a write there leaves its vtable whole.

class <T> Virt {
    pub var t: T

    pub virtual fn f(self) -> i32 {
        return 5
    }
}

class Base {
    pub var n: i32 = 4
}

class <T> Derived derives Base {
    pub var t: T
}

struct HoldVirt {
    var v: Virt<void>
    var x: u64
}

struct HoldDerived {
    var d: Derived<void>
    var x: u64
}

struct <T> Hold {
    var v: Virt<T>
    var x: u64
}

fn main() -> i32 {
    if sizeof Virt<void> == 0 || sizeof Derived<void> == 0 {
        return 1
    }

    var h = HoldVirt { v: Virt<void>(), x: 7 }
    if &h.x as usize - &h as usize < sizeof Virt<void> {
        return 2
    }

    h.x = 0
    if h.v.f() != 5 {
        return 3
    }

    var d = HoldDerived { d: Derived<void>(), x: 7 }
    d.x = 0
    if d.d.n != 4 {
        return 4
    }

    var g = Hold<void> { v: Virt<void>(), x: 7 }
    g.x = 0
    if g.v.f() != 5 {
        return 5
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
