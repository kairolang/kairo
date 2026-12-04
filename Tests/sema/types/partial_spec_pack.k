// A partial specialization whose pattern holds a pack expansion. One that
// ends its argument list with the partial's own pack, at the top level or
// nested, is selected by the registry (partial_spec_pack_select.k). An
// expansion before the end of its list cannot bind the pack: SC116E at
// that expansion, once per specialization, with a note there; one without
// a pack is unaffected.
class <T> Box {
    var v: T
}

struct <R, ...Args> Traits { }

struct <T, ...Args> Traits<Box<T>, Args...> {
    pub type P = T
}

struct <T, ...Args> Traits<*T, Args..., Args...> { }

struct <R> Plain { }
struct <T> Plain<Box<T>> {
    pub type P = T
}

// A pack nested in a record argument of the pattern is the same: the
// registry matches it just as it matches a top-level one.
struct <...T> Tup { }
struct <R> Nest { }
struct <...T> Nest<Tup<T...>> {
    pub type Q = i32
}
struct <R> Deep { }
struct <T, ...Args> Deep<*Tup<Box<T>, Args...>> { }

fn main() -> i32 {
    var p: Plain<Box<i32>>::P = 1
    return p
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: partial_spec_pack.k:17:32: error [SC116E]: a partial specialization whose pattern expands its pack before the end of an argument list is not yet supported
// CHECK-NEXT: partial_spec_pack.k:17:1: note [SC116N]: this partial specialization is never selected
