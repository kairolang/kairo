// A `derives` bound makes a pointer to the parameter a pointer to the base:
// in `fn <T derives Base>`, a `*T` converts to `*Base` (and through the
// base's own bases) as a `*Derived` does, implicitly, at a call and with
// `as`. Only a bound that is the target or reaches it relates the two;
// no bound, an `impl` bound or a `derives` bound on another class leaves
// the unrelated-pointer errors, and the conversion keeps `const`.

class Root { pub var r: i32 = 1 }
class Base derives Root { pub var a: i32 = 2 }
class Other { pub var z: i32 = 3 }
interface Named {
    fn name(const self) -> i32
}

fn take(p: *Base) -> i32 {
    return p->a
}

fn take_root(p: *Root) -> i32 {
    return p->r
}

fn <T derives Base> local(x: *T) -> i32 {
    var up: *Base = x
    return up->a
}

fn <T derives Base> call(x: *T) -> i32 = take(x) + take_root(x)
fn <T derives Base> ret(x: *T) -> *Base {
    return x
}

fn <T derives Base> cast(x: *T) -> *Root {
    return x as *Root
}

fn <T derives Base> nullable(x: *T?) -> *Base? {
    return x
}

fn <T derives Base> keep_const(x: *const T) -> *const Base {
    return x
}

fn <T> clause(x: *T) -> *Base requires T derives Base {
    return x
}

// --- refused -------------------------------------------------------------

fn <T> unbounded(x: *T) -> *Base {
    return x
}

fn <T impl Named> iface_only(x: *T) -> *Base {
    return x
}

fn <T derives Base> unrelated(x: *T) -> *Other {
    return x
}

fn <T derives Base> drops_const(x: *const T) -> *Base {
    return x
}

fn <T derives Base> cast_unrelated(x: *T) -> *Other {
    return x as *Other
}

fn <T derives Root> down_is_explicit(x: *T) -> *Base {
    return x
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: :{{([1-9]|[1-3][0-9]|4[0-8])}}:{{[0-9]+}}: error
// DIAG: :52:12: error [SC028E]: cannot convert '*T' to '*Base'
// DIAG: :56:12: error [SC028E]: cannot convert '*T' to '*Base'
// DIAG: :60:12: error [SC028E]: cannot convert '*T' to '*Other'
// DIAG: :64:12: error [SC028E]: cannot convert '*const T' to '*Base'
// DIAG: :68:12: error [SC091E]: pointer cast between unrelated types '*T' and '*Other'
// DIAG: :72:12: error [SC028E]: cannot convert '*T' to '*Base'
// DIAG-NOT: error
