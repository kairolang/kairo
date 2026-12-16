// A map or set literal in argument position takes its parameter's type, and
// its keys, values and elements take the parameter's key, value and element
// types (primitives.mdx, Literal inference: a parameter is an expected type),
// as a list literal does. It is ranked by its shape and typed after the
// overload is selected.

fn map_d(const m: {i64: i64}) -> i32 { return 0 }
fn map_f(const m: {i64: f64}) -> i32 { return 0 }
fn map_n(const m: {i64: i64}?) -> i32 { return 0 }
fn map_wide(const m: {i64: i32}) -> i32 { return 0 }
fn set_d(const s: {i64}) -> i32 { return 0 }
fn nest(const m: {i64: [i64]}) -> i32 { return 0 }
fn sets_in(const v: [{u64}]) -> i32 { return 0 }
fn u8_keys(const m: {u8: i32}) -> i32 { return 0 }
fn u8_set(const s: {u8}) -> i32 { return 0 }
fn pick(const m: {i32: i32}) -> i32 { return 0 }
fn pick(const m: {i64: i64}) -> i32 { return 0 }
fn <K impl Hash, V> key_of(const m: {K: V}) -> K? { return null }

fn ret() -> {i64: f64} {
    return {1: 10}
}

fn accepted(x: i32) {
    var a = map_d({1: 10, 2: 20})
    var b = map_f({1: 10, 2: 2.5})
    var c = map_n({1: 10})
    var d = map_wide({x: 1})
    var e = set_d({1, 2})
    var f = map_d({})
    var g = nest({1: [2, 3], 4: []})
    var h = sets_in([{1, 2}, {3}])
    var i: i32? = key_of({1: 10})
    var j: {i64: i64} = {1: 10}
}

fn rejected() {
    var a = u8_keys({300: 1})
    var b = u8_set({300})
    var c = map_d({1, 2})
    var d = set_d({1: 2})
    var e = pick({1: 2})
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: map_set_literal_argument.k:38:13: error [SC063E]: no matching overload for call to 'u8_keys'
// CHECK: map_set_literal_argument.k:39:13: error [SC063E]: no matching overload for call to 'u8_set'
// CHECK: map_set_literal_argument.k:40:13: error [SC063E]: no matching overload for call to 'map_d'
// CHECK: map_set_literal_argument.k:41:13: error [SC063E]: no matching overload for call to 'set_d'
// CHECK: map_set_literal_argument.k:42:13: error [SC064E]: call to 'pick' is ambiguous
