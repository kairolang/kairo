// `??` in a generic body at an instance whose value cannot be copied: an
// operand it cannot move from (a const, a field, one the other operand reads)
// and one read again later are errors at the instance, not the backend's. An
// instance that copies is fine.

fn <T> konst(const p: T?, d: T) -> T {
    return p ?? d
}

fn <T> fallback(p: T?, const d: T) -> T {
    return p ?? d
}

struct <T> Holder {
    var f: T?
}

fn <T> field(const h: *Holder<T>, d: T) -> T {
    return h->f ?? d
}

fn <T> again(p: T?, d: T) -> bool {
    var a = p ?? d
    return p?
}

fn main() -> i32 {
    var n: i32? = 1
    var m       = konst(n, 2) + fallback(n, 2)
    again(n, 2)
    var s: string? = "abc"
    konst(s, "z")
    fallback(s, "z")
    var h = Holder<string> { f: "f" }
    field(&h, "z")
    var t: string? = "abc"
    again(t, "z")
    return m
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: coalesce_generic_move_only_reject.k:32:5: error [SC182E]: cannot copy a value of type 'string' in 'konst<string>': '??' takes the value out of 'p', which it cannot move from here
// CHECK-DAG: coalesce_generic_move_only_reject.k:7:12: note [I900N]: 'p' is copied here, as a 'string'
// CHECK-DAG: coalesce_generic_move_only_reject.k:33:5: error [SC182E]: cannot copy a value of type 'string' in 'fallback<string>': '??' takes the value out of 'd'
// CHECK-DAG: coalesce_generic_move_only_reject.k:35:5: error [SC182E]: cannot copy a value of type 'string' in 'field<string>': '??' takes the value out of 'h->f'
// CHECK-DAG: coalesce_generic_move_only_reject.k:37:5: error [SC052E]: 'p' is used after being moved in 'again<string>'
