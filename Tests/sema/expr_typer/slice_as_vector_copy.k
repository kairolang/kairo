// `s as [T]` on a slice of Copyable elements is the slice's `op as`, the
// owning copy `s.to_vec()` makes: from a `[T;]`, a `[const T;]`, a
// const-qualified slice, a sub-slice, into a nullable vector, and in a
// generic body whose parameter is bounded by Copyable. The lowered form
// calls the operator; no vector constructor takes the slice.

fn takes_vec(const xs: [i32]) -> usize {
    return xs.size()
}

fn plain(s: [i32;]) -> usize {
    return takes_vec(s as [i32])
}

fn const_elems(s: [const i32;]) -> usize {
    return takes_vec(s as [i32])
}

fn const_slice(const s: [i32;]) -> usize {
    return takes_vec(s as [i32])
}

fn sub_slice(const v: [i32]) -> usize {
    return takes_vec(v[0..1] as [i32])
}

fn nullable(s: [i32;]) -> bool {
    var v? = s as [i32]?
    return v != null
}

fn strings(s: [const string;]) -> usize {
    var v = s as [string]
    return v.size()
}

fn <T impl Copyable> bounded(s: [T;]) -> [T] {
    return s as [T]
}

fn main() -> i32 {
    var v: [i32]  = [1, 2, 3]
    var s: [i32;] = v
    var g         = bounded<i32>(s)
    return (plain(s) + const_elems(s) + const_slice(s) + sub_slice(v) + g.size()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error [
// OK-NOT: warning [

// RUN: %kairo %s --type-check-only --print-lowered 2>&1 | %FileCheck %s --check-prefix=LOW
// The cast is a call through the operand (the `op as`), never a construction.
// LOW-LABEL: -- expression types --
// LOW:      <tu>::plain
// LOW:      CallExpr {{ *}}@ 12:22 {{ *}}: [i32]
// LOW-NEXT: ChainExpr {{ *}}@ 12:22
// LOW:      <tu>::const_elems
// LOW:      CallExpr {{ *}}@ 16:22 {{ *}}: [i32]
// LOW-NEXT: ChainExpr {{ *}}@ 16:22
// LOW:      <tu>::const_slice
// LOW:      CallExpr {{ *}}@ 20:22 {{ *}}: [i32]
// LOW-NEXT: ChainExpr {{ *}}@ 20:22
// LOW:      <tu>::sub_slice
// LOW:      CallExpr {{ *}}@ 24:22 {{ *}}: [i32]
// LOW-NEXT: ChainExpr {{ *}}@ 24:22
// LOW:      <tu>::nullable
// LOW:      CallExpr {{ *}}@ 28:14 {{ *}}: [i32]?
// LOW-NEXT: ChainExpr {{ *}}@ 28:14
// LOW:      <tu>::strings
// LOW:      CallExpr {{ *}}@ 33:13 {{ *}}: [string]
// LOW-NEXT: ChainExpr {{ *}}@ 33:13
