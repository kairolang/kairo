// The preprocessor skips only a branch it decides false: a literal, or a
// `defined!` of a Kairo macro, a -D name or a target macro. A condition it
// cannot fold (an `eval` constant, a comparison) is decided later by Sema,
// after imports are resolved, so @unchecked has no effect there and the
// import is resolved as in any `eval if`.

eval LIMIT = 4

@unchecked eval if LIMIT == 5 {
    import m::bad::oops
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: undecided_condition.k:10:5: error [R011E]: failed to resolve import path 'm::bad::oops'
