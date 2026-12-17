// @unchecked in a function body and in a `module` block.

module platform {
    @unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
        import m::bad::in_module
    }
}

fn main() -> i32 {
    @unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
        import m::bad::in_body
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error [" --allow-empty
