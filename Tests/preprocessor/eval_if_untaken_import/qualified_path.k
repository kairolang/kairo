// A module named by its full path only inside an untaken `eval if` branch is
// not loaded: the branch is dropped before a name in it is bound, so
// bad.k, which fails to type-check, is never checked. With the name defined
// the branch is taken and the path loads it.

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    fn pick() -> i32 {
        return self::inputs::bad::bad()
    }
} else {
    fn pick() -> i32 {
        return 0
    }
}

fn main() -> i32 {
    return pick()
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// RUN: { %kairo %s --type-check-only -D __KAIRO_TEST_NO_SUCH_MACRO__ 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefix=TAKEN
// TAKEN: bad.k:4:12: error [SC028E]: cannot convert 'string' to 'i32'
