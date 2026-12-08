// An import in an `eval if` branch the target does not take must resolve,
// but its module is not loaded for it: bad.k, which fails to type-check,
// is never checked. An alias, a wildcard, the `else` of a taken branch and
// a branch in a function body all count. --print-imports lists each such
// import with the file it resolves to and no edge, and bad.k has no entry
// of its own. With the name defined every branch is taken and bad.k is
// checked.

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import bad as b
    import bad::*
}

eval if !defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    fn pick() -> i32 {
        return 0
    }
} else {
    import bad as other

    fn pick() -> i32 {
        return other::bad()
    }
}

fn main() -> i32 {
    eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
        import bad as in_body
        return in_body::bad()
    }

    return pick()
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -I %S/inputs --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// RUN: { %kairo %s -I %S/inputs --type-check-only -D __KAIRO_TEST_NO_SUCH_MACRO__ 2>&1 || true; } \
// RUN:   | %FileCheck %s --check-prefix=TAKEN
// TAKEN: bad.k:4:12: error [SC028E]: cannot convert 'string' to 'i32'
// RUN: %kairo %s -I %S/inputs --type-check-only --print-imports 2>&1 \
// RUN:   | %FileCheck %s --check-prefix=IMP
// IMP: [plain, untaken] bad as b resolves to fid [[BAD:[0-9]+]]
// IMP-NEXT: [wildcard, untaken] bad resolves to fid [[BAD]]
// IMP-NEXT: [plain, untaken] bad as other resolves to fid [[BAD]]
// IMP-NEXT: [plain, block, untaken] bad as in_body resolves to fid [[BAD]]
// IMP-NOT: fid [[BAD]]:
