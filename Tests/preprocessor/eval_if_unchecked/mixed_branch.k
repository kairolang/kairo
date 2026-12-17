// Only imports are skipped in an untaken @unchecked branch. The other
// declarations in it keep their meaning: the branch declares nothing, so a
// use of its function outside the branch is an undeclared name, and its
// body is still not type-checked.

@unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import m::bad::oops
    import std::io::no_such_name

    pub fn only_here() -> i32 {
        return not_declared_anywhere
    }
}

fn main() -> i32 {
    return only_here()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: mixed_branch.k:16:12: error [R020E]: use of undeclared identifier 'only_here'
