// `eval(maybe) fn` is accepted wherever `eval fn` is: file scope, a module,
// a class body, a generic function, a local function, after another modifier,
// and `eval (x)` stays the unary expression it was.

eval(maybe) fn at_top() -> i32 = 1

module m {
    eval(maybe) fn in_module() -> i32 = 2
    eval(maybe) fn <T> generic(x: T) -> T = x
    pub eval(maybe) fn exported() -> i32 = 3
}

class C {
    eval(maybe) fn member(self) -> i32 = 4
    pub static eval(maybe) fn made() -> i32 = 5
    pub eval(maybe) inline fn spelled_late(self) -> i32 = 6
}

fn expr_still_works(n: i32) -> i32 {
    eval(maybe) fn local() -> i32 {
        return 7
    }

    eval (1 + 2)
    return local() + n + (eval (1 + 2))
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: error
