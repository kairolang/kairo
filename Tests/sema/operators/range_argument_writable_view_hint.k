// A range subscript passed as an argument is a read: `v[a..b]` takes the
// read form and is `[const T;]`, which a `[T;]` parameter refuses (SC063E).
// On a mutable vector or array the place form would have given the `[T;]`,
// so the candidate note says to bind a writable view first. On a const
// container there is no writable view: the note does not suggest one.

fn fill_first(a: [i32;]) { a[0] = 5 }

fn mutable_vector() {
    var v: [i32] = [1, 2, 3]
    fill_first(v[..])
    fill_first(v[1..])
}

fn mutable_array() {
    var arr: [i32; 3] = [1, 2, 3]
    fill_first(arr[0..2])
}

fn const_vector() {
    const c: [i32] = [1, 2, 3]
    fill_first(c[..])
}

fn bound_first() {
    var v: [i32] = [1, 2, 3]
    var s: [i32;] = v[0..2]
    fill_first(s)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.diag
// RUN: %FileCheck %s --check-prefix=DIAG < %t.diag
// DIAG:      range_argument_writable_view_hint.k:11:5: error [SC063E]: no matching overload for call to 'fill_first'
// DIAG-NEXT: {{.*}}:7:1: note [I900N]: candidate not viable: cannot convert argument of type '[const i32;]' to parameter 'a' of type '[i32;]'; a range subscript passed as an argument is read through 'op []'; bind a writable view first: 'var s: [i32;] = v[..]'
// DIAG:      range_argument_writable_view_hint.k:12:5: error [SC063E]
// DIAG-NEXT: {{.*}}:7:1: note [I900N]: {{.*}}; bind a writable view first: 'var s: [i32;] = v[1..]'
// DIAG:      range_argument_writable_view_hint.k:17:5: error [SC063E]
// DIAG-NEXT: {{.*}}:7:1: note [I900N]: {{.*}}; bind a writable view first: 'var s: [i32;] = arr[0..2]'
// DIAG:      range_argument_writable_view_hint.k:22:5: error [SC063E]
// DIAG-NOT:  writable view
// DIAG-NOT:  error
