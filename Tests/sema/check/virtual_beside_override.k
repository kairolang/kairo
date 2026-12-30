// `virtual` and `override` exclude each other, in either order: a method that
// overrides is virtual already. The fix-it removes `virtual`

class Base {
    virtual fn one(self) -> i32 { return 1 }
    virtual fn two(self) -> i32 { return 1 }
    virtual fn three(self) -> i32 { return 1 }
}

class Derived derives Base {
    virtual override fn one(self) -> i32 { return 2 }
    // CHECK: virtual_beside_override.k:[[@LINE-1]]:5: error [SC375E]: a method cannot be both 'virtual' and 'override'; one that overrides is virtual already
    // CHECK: fix-it:"{{.*}}":{[[@LINE-2]]:5-[[@LINE-2]]:12}:""
    override virtual fn two(self) -> i32 { return 2 }
    // CHECK: virtual_beside_override.k:[[@LINE-1]]:14: error [SC375E]: a method cannot be both 'virtual' and 'override'; one that overrides is virtual already
    override fn three(self) -> i32 { return 2 }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
