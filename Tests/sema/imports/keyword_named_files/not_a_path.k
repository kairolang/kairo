// Only storage classes, declaration modifiers and declaration introducers
// read as a name before `::`. `macro` is not one (a statement starting with
// it is a macro definition), so `import self::macro` still needs `#`. A
// keyword that takes an operand keeps it: `return ::m::f()` is a rooted path
// after `return`. Without `::` after it, `thread` is the keyword.

module m {
    pub fn f() -> i32 { return 1 }
}

import self::macro

fn g() -> i32 {
    var t = thread
    return ::m::f()
}

fn main() -> i32 { return g() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: not_a_path.k:11:1: error [S046E]: expected a module path after 'self::'
// CHECK: not_a_path.k:14:19: error [S052E]: expected expression, found 'new line'
