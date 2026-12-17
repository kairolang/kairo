// @unchecked on an `eval if`: the untaken branch's import is not name
// checked, so a name its module does not declare is no error. With the name
// defined the branch is taken and the name is checked as any live one is.

@unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import std::io::no_such_name
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error [" --allow-empty
// RUN: { %kairo %s --type-check-only -D __KAIRO_TEST_NO_SUCH_MACRO__ 2>&1 || true; } | %FileCheck %s --check-prefix=TAKEN
// TAKEN: missing_name.k:6:{{[0-9]+}}: error [R015E]: 'no_such_name' is not declared in module 'io'
