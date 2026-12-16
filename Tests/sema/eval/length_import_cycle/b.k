// Imported by a.k, which it imports.
import self::a::f

pub class B {
    pub var a: [i32; f(3)]
    pub fn B(self) { }
}

pub fn take(const p: [i32; f(3)]) -> i32 {
    return p[0]
}
