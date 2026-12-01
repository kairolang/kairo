// `@relocatable` takes no arguments. Written with one it is SC144E and acts
// as if absent: the class is not checked for relocatability (no SC356E for
// its copyable field). Written bare it is checked.

class Cp {
    pub var a: usize
    pub fn Cp(self) { self.a = 1 }
    @copy pub fn Cp(self, const other: Self) { self.a = other.a }
}

@relocatable(x)
class R {
    pub var c: Cp
    pub fn R(self) { }
}

@relocatable
class RB {
    pub var c: Cp
    pub fn RB(self) { }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: rejected_relocatable_attr_no_effect.k:11:1: error [SC144E]: '@relocatable' takes no arguments
// CHECK: rejected_relocatable_attr_no_effect.k:17:1: error [SC356E]: '@relocatable' cannot be applied to 'RB': its field 'c' of type 'Cp' is not relocatable
