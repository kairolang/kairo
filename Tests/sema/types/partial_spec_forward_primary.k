// A generic primary that is only declared, beside a defined partial
// specialization. An instance the partial serves is complete: held by
// value, built by default, its members read. An instance no partial serves
// is the primary's and has no body: holding it by value, building it or
// naming one of its members is an error at the use, never one from the
// backend.
struct <T, V> Fwd

struct <T, V> Fwd<*T, V> {
    eval WHICH: i32 = 1
    var a: i32 = 3
}

struct Served {
    var held: Fwd<*i32, i8>
}

fn served() -> i32 {
    var x: Fwd<*i32, i8>
    return x.a + Fwd<*u8, bool>::WHICH
}

fn by_pointer(p: *Fwd<i32, i8>?) -> bool {
    return p == &null
}

struct Unserved {
    var held: Fwd<i32, i8>
}

fn unserved() -> i32 {
    var y: Fwd<i32, i8>
    return Fwd<u8, bool>::WHICH
}

// A partial written without a body serves its instances with none, whatever
// the primary has.
struct <T> Held {
    var a: i32 = 1
}

struct <T> Held<*T>

fn bodiless_partial() -> i32 {
    var h: Held<*i32>
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :28:5: error [SC227E]: 'Unserved' holds 'Fwd' by value, but 'Fwd' is only forward-declared, so its size is unknown
// CHECK-DAG: :7:1: note [SC227N]: 'Fwd' is forward-declared here and never defined
// CHECK-DAG: :32:5: error [SC179E]: 'y' is declared without an initializer, and 'Fwd' is only forward-declared
// CHECK-DAG: :7:1: note [I900N]: 'Fwd<{{.*}}>' takes its body from this declaration of 'Fwd', which has none
// CHECK-DAG: :33:{{[0-9]+}}: error [R025E]: no member named 'WHICH' in 'Fwd'
// CHECK-DAG: :45:5: error [SC179E]: 'h' is declared without an initializer, and 'Held' is only forward-declared
// CHECK-DAG: :42:1: note [I900N]: 'Held<{{.*}}>' takes its body from this declaration of 'Held', which has none
