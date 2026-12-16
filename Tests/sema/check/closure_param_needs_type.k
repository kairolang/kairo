fn <A, B> app(f: fn(A) -> B, x: A) -> B = f(x)

fn main() -> i32 {
    var r = app(fn (x) = x + 1, 1)
    var s = app(fn (i32) -> i32 = 3, 1)
    var t = app(fn (v: Missing) -> i32 = 3, 1)
    return 0
}

// --- lit wiring ---
// A closure parameter written as a lone name is read as a type; when no type has the name, the
// error says that the parameter needs a type. A named parameter's unknown type and a
// parameter that is only a type are not that.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: closure_param_needs_type.k:4:21: error [SC087E]: closure parameter 'x' needs a type annotation
// CHECK-DAG: closure_param_needs_type.k:6:24: error [R021E]: unknown type name 'Missing'
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOT
// NOT-NOT: unknown type name 'x'
// NOT-NOT: closure_param_needs_type.k:5:
