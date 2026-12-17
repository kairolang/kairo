// The attribute belongs to one `eval if`. An import in an `eval if` nested
// inside an untaken @unchecked branch is skipped with it. In a taken
// branch the nested `eval if` is its own statement: unmarked it keeps the
// name check.

@unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO___2) {
        import m::bad::inner
    }
    import m::bad::outer
}

@unchecked eval if !defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    @unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO___2) {
        import m::bad::marked
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error [" --allow-empty
