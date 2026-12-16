// `T { }` on a generic parameter builds a T, and a body builds a T only
// through a constructor its bounds promise: `T()` and `T::Node { }` ask the
// same bound list. With none it is the bound error at the braces (R051E with
// no bound at all, R025E with bounds that lack it), never an internal error
// in code generation. A field list is refused too, since no bound promises
// fields. A bound that declares the constructor makes `T { }` legal. The
// builtin `Default` asks for a static `make_default`, which is no constructor
// requirement, so it grants none (`builtin_default`).

interface Defaultable {
    fn Defaultable(self)
}

interface Sized {
    fn size(const self) -> i32
}

fn <T> unbounded() -> T {
    return T{}
}

fn <T impl Sized> no_ctor() -> T {
    return T{}
}

fn <T impl Defaultable> with_fields() -> T {
    return T { x: 1 }
}

fn <T impl Defaultable> fine() -> T {
    return T{}
}

fn <T impl Defaultable> fine_local() -> T {
    var t = T{}
    return t
}

fn <T impl Default> builtin_default() -> T {
    return T{}
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not=I011W
// CHECK: param_named_init_errors.k:19:12: error [R051E]: building 'T' needs a bound that declares a constructor taking no arguments
// CHECK-NEXT: param_named_init_errors.k:18:5: note [R051N]: 'T' is declared with no bound
// CHECK: param_named_init_errors.k:23:12: error [R025E]: building 'T' needs a bound that declares a constructor taking no arguments; none of the bounds of 'T' does
// CHECK-NEXT: param_named_init_errors.k:22:5: note [I900N]: 'T' is declared here; add the requirement to one of its interfaces, or bound it by one that declares it
// CHECK: param_named_init_errors.k:27:12: error [SC088E]: 'T' is a generic parameter: a generic body knows none of its fields
// CHECK-NEXT: param_named_init_errors.k:26:5: note [I900N]: 'T' is declared here; build it through a constructor bound
// CHECK: param_named_init_errors.k:40:12: error [R025E]: building 'T' needs a bound that declares a constructor taking no arguments; none of the bounds of 'T' does
// CHECK-NEXT: param_named_init_errors.k:39:5: note [I900N]: 'T' is declared here; add the requirement to one of its interfaces, or bound it by one that declares it
