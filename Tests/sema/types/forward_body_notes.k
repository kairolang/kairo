// An error that needs a type's body points at the declaration that has
// none: a member of a type only ever forward-declared, or of an instance
// no partial serves, gets a note there beside R025E; a by-value use of an
// instance a body-less partial serves points at that partial, not at the
// defined primary. A type with a body gets no such note.
struct Plain

struct <T, V> Fwd

struct <T, V> Fwd<*T, V> {
    eval WHICH: i32 = 1
}

struct Defined {
    var a: i32 = 1
}

struct <T> Held {
    var a: i32 = 1
}

struct <T> Held<*T>

struct HoldsHeld {
    var h: Held<*i32>
}

fn take(h: Held<*i32>) -> i32 {
    return 0
}

fn members() -> i32 {
    var q = Plain::X
    return Fwd<u8, bool>::WHICH + Fwd<*u8, bool>::WHICH + Defined::NOPE
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="note ["
// CHECK-DAG: :25:5: error [SC227E]: 'HoldsHeld' holds 'Held' by value, but 'Held' is only forward-declared, so its size is unknown
// CHECK-DAG: :22:1: note [SC227N]: 'Held' is forward-declared here and never defined
// CHECK-DAG: :28:{{[0-9]+}}: error [SC227E]: parameter 'h' holds 'Held<*i32>' by value, but 'Held<*i32>' is only forward-declared, so its size is unknown
// CHECK-DAG: :22:1: note [SC227N]: 'Held<*i32>' is forward-declared here and never defined
// CHECK-DAG: :33:20: error [R025E]: no member named 'X' in 'Plain'
// CHECK-DAG: :6:1: note [I900N]: 'Plain' is forward-declared here and never defined
// CHECK-DAG: :34:27: error [R025E]: no member named 'WHICH' in 'Fwd'
// CHECK-DAG: :8:1: note [I900N]: 'Fwd<u8, bool>' takes its body from this declaration of 'Fwd', which has none
// CHECK-DAG: :34:{{[0-9]+}}: error [R025E]: no member named 'NOPE' in 'Defined'
