// A `derives` bound is held to a generic body's bounds as an `impl` bound
// is (forwarded_bounds.k, generic_record_bounds_forwarded.k): passing a U to
// `fn <T derives Base>`, constructing `DBox<U>` or naming it in a type needs
// U bounded by `derives Base` or by a class that derives it. R051E for an
// unbounded parameter, with a fix-it adding the bound; R025E for one bounded
// by something else, an `impl` bound included.
//
// Granted: the base itself, a class deriving it, a record's own parameter.

interface Loud {
    fn loud(const self) -> i32
}

class Base {
    pub var z: i32 = 0
}

class Mid derives Base { }

class Other { }

fn <T derives Base> take(x: *T) -> i32 = 0

class <T derives Base> DBox {
    pub var n: i32 = 0

    pub fn same(self, o: *DBox<T>) -> i32 = 0
}

fn <U> call(u: *U) -> i32 = take(u)

fn <U derives Other> call_other(u: *U) -> i32 = take(u)

fn <U impl Loud> call_iface(u: *U) -> i32 = take(u)

fn <U> build() -> i32 {
    var b = DBox<U>()
    return 0
}

fn <U> named(b: *DBox<U>) -> i32 = 0

// Granted.
fn <U derives Base> good(u: *U) -> i32 {
    var b = DBox<U>()
    return take(u)
}

fn <U derives Mid> good_derived(u: *U, b: *DBox<U>) -> i32 = take(u)

fn main() -> i32 {
    var m = Mid()
    return take(&m)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:30:29: error [R051E]: 'take' needs 'U' to derive 'Base'
// DIAG: {{.*}}:22:5: note [I900N]: required by this bound
// DIAG: {{.*}}:30:5: note [R051N]: 'U' is declared with no bound
// DIAG: {{.*}}:32:49: error [R025E]: 'take' needs 'U' to derive 'Base'; none of the bounds of 'U' does
// DIAG: {{.*}}:22:5: note [I900N]: required by this bound
// DIAG: {{.*}}:32:5: note [I900N]: 'U' is declared here; bound it 'derives Base' too, or by a class that derives it
// DIAG: {{.*}}:34:45: error [R025E]: 'take' needs 'U' to derive 'Base'; none of the bounds of 'U' does
// DIAG: {{.*}}:37:13: error [R051E]: 'DBox' needs 'U' to derive 'Base'
// DIAG: {{.*}}:24:8: note [I900N]: required by this bound
// DIAG: {{.*}}:41:18: error [R051E]: 'DBox' needs 'U' to derive 'Base'
