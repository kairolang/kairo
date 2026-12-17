// The same branch with nothing outside it using its function: no error.
// The branch's body is dropped untyped, as in any untaken branch.

@unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import m::bad::oops

    pub fn only_here() -> i32 {
        return not_declared_anywhere
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error [" --allow-empty
