// A slice casts to the vector of its own elements: `s as [T]` is the
// owning copy `[T]::from_slice(s)` also makes. A slice, a const slice, an
// expression operand and a nullable target are accepted, as are the call
// itself and a vector cast to its own type. A vector of other elements is
// SC027E with no fix-it, naming the vector the slice does convert to.
// A slice still never becomes a vector without a cast or a call: the
// conversion allocates.

fn takes_vec(const xs: [i32]) -> usize { return xs.size() }

fn written(const s: [i32;]) -> usize { return takes_vec(s as [i32]) }
fn const_elems(const s: [const i32;]) -> usize { return takes_vec(s as [i32]) }
fn sub_slice(const v: [i32]) -> usize { return takes_vec(v[0..1] as [i32]) }
fn called(const s: [i32;]) -> usize { return takes_vec([i32]::from_slice(s)) }
fn same(const v: [i32]) -> usize { return takes_vec(v as [i32]) }
fn nullable(const s: [i32;]) -> bool { var v = s as [i32]?; return v == null }
fn widened(const s: [i32;]) -> usize { var v = s as [i64]; return v.size() }

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    var s: [i32;] = v
    return called(s) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -w 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// DIAG: :17:48: error [SC027E]: no conversion from 'const [i32;]' to '[i64]': a slice converts only to a vector of its own elements, '[i32]'
// DIAG-NOT: fix-it
