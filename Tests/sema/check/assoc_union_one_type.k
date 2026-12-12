// `derives Eq + Hash` makes the two `type Of`s one associated type, so a
// body over `W impl EqHash` passes its `W::Of` to Hash's requirement as it
// does to Eq's. Only same-named types merge: `W::Key` is still no `W::Of`.

interface Eq   { type Of; static fn eq(a: Self::Of, b: Self::Of) -> bool }
interface Hash { type Of; type Key; static fn hash(a: Self::Of) -> i64 }
interface EqHash derives Eq + Hash { }

fn <W impl EqHash> check_same(a: W::Of, b: W::Of) -> bool {
    var e = W::eq(a, b)
    return e && W::hash(a) == W::hash(b)
}

fn <W impl EqHash> rehash(a: W::Of) -> i64 = W::hash(a) + W::hash(a)

fn <W impl EqHash> not_of(k: W::Key) -> i64 = W::hash(k)

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: assoc_union_one_type.k:16:47: error [SC063E]: no matching overload for call to 'hash'
