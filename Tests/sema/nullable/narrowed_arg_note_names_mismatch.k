// A nullable place narrowed by the flow (`if pa == &null { return }`) and
// passed where its value fits is no mismatch: when another argument is the
// one no candidate takes, the candidate note names that argument. A place
// whose value fits no better (a `*const B` for a `*B?`) keeps its note.

class A { pub var n: i32 = 0 }
class B { pub var n: i32 = 0 }
class C { pub var n: i32 = 0 }

fn take(a: *A, b: *B?) -> i32 {
    return a->n
}

fn keep(p: *B?) -> i32 {
    return 1
}

fn each(xs: [*A?], c: *C) -> i32 {
    var t = 0
    for var i: usize = 0; i < xs.size(); ++i {
        var *pa? = xs[i]
        if pa == &null {
            continue
        }

        t += take(pa, c)
    }

    return t
}

fn main() -> i32 {
    var x = A()
    var c = C()
    var b = B()
    var pa: *A? = &x
    if pa == &null {
        return 1
    }

    var ok = take(pa, &null)
    var cb: *const B? = const &b
    return ok + take(pa, &c) + keep(cb)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error --implicit-check-not="parameter 'a'"
// CHECK:      narrowed_arg_note_names_mismatch.k:26:14: error [SC063E]: no matching overload for call to 'take'
// CHECK-NEXT: narrowed_arg_note_names_mismatch.k:10:1: note [{{[A-Z0-9]+}}]: candidate not viable: cannot convert argument of type '*C' to parameter 'b' of type '*B?'
// CHECK:      narrowed_arg_note_names_mismatch.k:43:17: error [SC063E]: no matching overload for call to 'take'
// CHECK-NEXT: narrowed_arg_note_names_mismatch.k:10:1: note [{{[A-Z0-9]+}}]: candidate not viable: cannot convert argument of type '*C' to parameter 'b' of type '*B?'
// CHECK:      narrowed_arg_note_names_mismatch.k:43:32: error [SC063E]: no matching overload for call to 'keep'
// CHECK-NEXT: narrowed_arg_note_names_mismatch.k:14:1: note [{{[A-Z0-9]+}}]: candidate not viable: cannot convert argument of type '*const B?' to parameter 'p' of type '*B?'
