// A generic extension's `op as` converts only a receiver whose arguments
// meet the extension's bounds, as any member of it is called only there
// (extends.mdx, Generic Extends): `x as T` on another instance is SC162E at
// the cast, naming the bound, for a bound in the parameter list and one in
// the requires clause alike. An instance that meets them converts.

class Plain {
    pub var n: i32 = 3
}

class Token {
    pub var id: i32 = 0

    @move fn Token(self, other: Self) {
        self.id = other.id
    }
}

class <T> Box {
    pub var v: T
}

extend <T impl Copyable> Box<T> {
    pub fn op as (const self) -> i64 {
        return 1
    }
}

extend <T> Box<T> requires T impl Copyable {
    pub fn op as (const self) -> i32 {
        return 2
    }
}

fn good(const b: Box<Plain>) -> i64 {
    return (b as i64) + (b as i32)
}

fn bad_param_bound(const b: Box<Token>) -> i64 {
    return b as i64
    // CHECK: extension_op_as_bound_unmet.k:[[@LINE-1]]:12: error [SC162E]: 'Token' does not conform to 'Copyable'
    // CHECK: extension_op_as_bound_unmet.k:23:9: note [I900N]: required by this bound
}

fn bad_requires_bound(const b: Box<Token>) -> i32 {
    return b as i32
    // CHECK: extension_op_as_bound_unmet.k:[[@LINE-1]]:12: error [SC162E]: 'Token' does not conform to 'Copyable'
    // CHECK: extension_op_as_bound_unmet.k:29:28: note [I900N]: required by this bound
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
