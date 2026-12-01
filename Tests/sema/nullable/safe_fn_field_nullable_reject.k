// `x?.cb(1)` peels only the null that `?.` adds. A function-pointer field
// that is itself nullable keeps its own null, so calling it is SC098E, as
// it is without the `?.`.

class F {
    pub var cb: (fn(i32) -> i32)? = null
    fn F(self) { }
}

fn main() -> i32 {
    var f: F? = F()
    var r = f?.cb(1)
    return r ?? 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: safe_fn_field_nullable_reject.k:12:13: error [SC098E]: {{.*}}may be null; unwrap it before calling
