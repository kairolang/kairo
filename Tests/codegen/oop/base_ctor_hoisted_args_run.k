// A `match` and a `??` as arguments of a base initializer, `A::A(self, ...)`:
// each is evaluated before the mem-initializer and reaches the base.

class A {
    pub var value: i32
    fn A(self, v: i32) { self.value = v }
}

class ByMatch derives A {
    fn ByMatch(self, v: i32) {
        A::A(self, match v {
            case 1 => 10
            case 2 => 20
            default => 99
        })
    }
}

class ByOr derives A {
    fn ByOr(self, v: i32?) { A::A(self, v ?? 7) }
}

fn main() -> i32 {
    var m1 = ByMatch(1)
    var m2 = ByMatch(2)
    var m3 = ByMatch(5)
    if m1.value != 10 { return 1 }
    if m2.value != 20 { return 2 }
    if m3.value != 99 { return 3 }
    var n: i32? = null
    var o1 = ByOr(n)
    var o2 = ByOr(4)
    if o1.value != 7 { return 4 }
    if o2.value != 4 { return 5 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
