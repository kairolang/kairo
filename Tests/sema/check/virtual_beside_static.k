// `static` excludes `virtual` and `override`, in either order. A method that
// takes `self` is not static, so the fix-it removes that word; one with no
// `self` is, and loses the other. Checking goes on past the error.

class Base {
    virtual static fn one(self) -> i32 { return 1 }
    // CHECK: virtual_beside_static.k:[[@LINE-1]]:13: error [SC375E]: a method cannot be both 'static' and 'virtual'; one that takes 'self' is not 'static'
    // CHECK: fix-it:"{{.*}}":{[[@LINE-2]]:13-[[@LINE-2]]:19}:""
    static virtual fn two(const self) -> i32 { return 1 }
    // CHECK: virtual_beside_static.k:[[@LINE-1]]:5: error [SC375E]: a method cannot be both 'static' and 'virtual'; one that takes 'self' is not 'static'
    virtual fn three(self) -> i32 { return 1 }
    static fn four() -> i32 { return 1 }
}

class Derived derives Base {
    override static fn one(self) -> i32 { return 2 }
    // CHECK: virtual_beside_static.k:[[@LINE-1]]:14: error [SC375E]: a method cannot be both 'static' and 'override'; one that takes 'self' is not 'static'
    override fn three(self) -> i32 { return 2 }
    virtual static fn five() -> i32 { return 2 }
    // CHECK: virtual_beside_static.k:[[@LINE-1]]:5: error [SC375E]: 'five' cannot be 'virtual': a method with no 'self' is never virtual and overrides nothing
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
