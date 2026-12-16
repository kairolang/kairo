// `T(args)` in a bounded body constructs a T through a constructor
// requirement of one of T's bounds (interfaces-requirements.mdx, Constructor
// Requirements), so its arguments are checked against that requirement's
// parameters, with Self as T, like any call: a `string` is not an `i32`.

interface Sized {
    fn Sized(self, n: i32)
}

fn <T impl Sized> good() -> T {
    return T(7)
}

fn <T impl Sized> bad() -> T {
    return T("seven")
// CHECK: bound_ctor_args.k:[[@LINE-1]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'T'
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
