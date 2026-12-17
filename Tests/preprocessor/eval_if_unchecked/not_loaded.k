// The module an @unchecked untaken import names is not loaded: bad.k, which
// fails to type-check, is never checked, whatever the import's shape (a
// named one included, which an unmarked untaken import loads to check its
// names). --print-imports lists none of them. With the name defined the
// branch is taken and bad.k is checked.

@unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import bad::{bad}
    import bad::bad
    import bad as b
    import bad::*
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -I %S/inputs --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error [" --allow-empty
// RUN: %kairo %s -I %S/inputs --type-check-only --print-imports 2>&1 | %FileCheck %s --check-prefix=IMP --implicit-check-not=untaken
// IMP: -- imports:
// RUN: { %kairo %s -I %S/inputs --type-check-only -D __KAIRO_TEST_NO_SUCH_MACRO__ 2>&1 || true; } | %FileCheck %s --check-prefix=TAKEN
// TAKEN: bad.k:4:12: error [SC028E]: cannot convert 'string' to 'i32'
