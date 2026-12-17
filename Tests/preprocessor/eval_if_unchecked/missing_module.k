// @unchecked on an `eval if`: the untaken branch's import is not resolved, so
// a module that does not exist is no error. With the name defined the branch
// is taken and the import fails as any live one does.

@unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import m::bad::oops
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error [" --allow-empty
// RUN: { %kairo %s --type-check-only -D __KAIRO_TEST_NO_SUCH_MACRO__ 2>&1 || true; } | %FileCheck %s --check-prefix=TAKEN
// TAKEN: missing_module.k:6:5: error [R011E]: failed to resolve import path 'm::bad::oops'
