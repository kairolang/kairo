// A call that meets neither of two overloads split by a `derives` bound is
// rejected by Kairo at the call, naming the bound it does not meet; the
// `!(T derives B)` overload is not chosen for a type that derives B.

class Base {
    pub fn Base(self) {}
}

class Mid derives Base {
    pub fn Mid(self) {}
}

fn <T> only_base(const x: T) -> i32 requires T derives Base {
    return 1
}

fn <T> not_base(const x: T) -> i32 requires !(T derives Base) {
    return 2
}

fn main() -> i32 {
    return only_base(3) + not_base(Mid())
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: overload_derives_reject.k:22:12: error [SC156E]: 'i32' does not derive 'Base'
// CHECK: overload_derives_reject.k:22:27: error [SC300E]: 'not_base<Mid>' cannot be used: its 'requires' clause does not hold
