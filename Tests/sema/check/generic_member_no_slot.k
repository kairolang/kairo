// A method with generic parameters of its own has no slot in a dispatch
// table, so it is never virtual and overrides nothing (SC375E); without the
// keyword it is an ordinary method beside the base's virtual one.

class Base {
    pub virtual fn val(const self) -> i32 { return 8 }
    pub virtual fn <T> put(self, x: T) { }
}

class Keyword derives Base {
    override fn <T> val(const self) -> i32 { return 4 }
}

class <K> Generic derives Base {
    pub virtual fn <T> other(const self, k: K) -> i32 { return 4 }
}

class Plain derives Base {
    pub fn <T> other(const self, x: T) -> i32 { return 4 }
    pub override fn val(const self) -> i32 { return 5 }
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generic_member_no_slot.k:7:9: error [SC375E]: 'put' cannot be 'virtual': a method with generic parameters of its own is never virtual and overrides nothing
// CHECK: generic_member_no_slot.k:11:5: error [SC375E]: 'val' cannot be 'override': a method with generic parameters of its own is never virtual and overrides nothing
// CHECK: generic_member_no_slot.k:15:9: error [SC375E]: 'other' cannot be 'virtual': a method with generic parameters of its own is never virtual and overrides nothing
