// A name two bounds of T ask for is a tie wherever no `eval if` condition
// around the call gives one of them alone.

interface First {
    static eval fn size() -> i32
}
interface Second {
    static eval fn size() -> i32
}
interface Third {
    fn third(const self) -> i32
}

// one clause gives both
fn <T> clause() -> i32 requires T impl First && T impl Second {
    return T::size()
}

// one condition gives both
fn <T> condition() -> i32 {
    eval if T impl First && T impl Second {
        return T::size()
    }

    return 0
}

// the condition gives neither
fn <T> unrelated() -> i32 requires T impl First && T impl Second {
    eval if T impl Third {
        return T::size()
    }

    return 0
}

// the `else` is not the branch the condition bounds
fn <T> in_else() -> i32 requires T impl First && T impl Second {
    eval if T impl Second {
        return T::size()
    } else {
        return T::size()
    }
}

// another parameter's condition
fn <T, U> other_param() -> i32 requires T impl First && T impl Second {
    eval if U impl Second {
        return T::size()
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: eval_if_same_name_tie.k:16:{{[0-9]+}}: error [SC064E]: call to 'size' is ambiguous
// CHECK-DAG: eval_if_same_name_tie.k:22:{{[0-9]+}}: error [SC064E]: call to 'size' is ambiguous
// CHECK-DAG: eval_if_same_name_tie.k:31:{{[0-9]+}}: error [SC064E]: call to 'size' is ambiguous
// CHECK-DAG: eval_if_same_name_tie.k:42:{{[0-9]+}}: error [SC064E]: call to 'size' is ambiguous
// CHECK-DAG: eval_if_same_name_tie.k:49:{{[0-9]+}}: error [SC064E]: call to 'size' is ambiguous
