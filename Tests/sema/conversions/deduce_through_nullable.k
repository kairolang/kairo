// Deduction is structural: a dependent parameter is matched against the
// argument's type as written, and only a parameter that is not dependent
// takes an argument through an implicit conversion. A plain `*B` or `i32`
// therefore deduces nothing for `*T?` or `T?`, though either converts to
// the nullable once T is known: write the argument (`opt<B>(pb)`) or pass
// a nullable.

class B {
    pub var a: i32 = 1
}

fn <T> opt(p: *T?) -> i32 {
    return 0
}

fn <T> val(x: T?) -> i32 {
    return 0
}

fn concrete(p: *B?) -> i32 {
    return 0
}

fn main() -> i32 {
    var b       = B()
    var pb: *B  = &b
    var nb: *B? = &b
    var r       = concrete(pb) + opt<B>(pb) + opt(nb) + val<i32>(5)
    r += opt(pb)
    r += val(5)
    return r
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: :{{([1-9]|1[0-9]|2[0-8])}}:{{[0-9]+}}: error
// DIAG: :29:10: error [SC063E]: no matching overload for call to 'opt'
// DIAG: note [I900N]: candidate not viable: cannot convert argument of type '*B' to parameter 'p' of type '*T?'
// DIAG: :30:10: error [SC063E]: no matching overload for call to 'val'
// DIAG-NOT: error
