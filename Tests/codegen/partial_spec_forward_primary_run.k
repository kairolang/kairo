// A generic primary that is only declared, beside a defined partial
// specialization. An instance the partial serves is a complete type: its
// static constant and its fields are read, and it is held by value. An
// instance no partial serves is the primary's, which has no body: it is
// usable through a pointer only, as any forward-declared type is.
struct <T, V> Fwd

struct <T, V> Fwd<*T, V> {
    eval WHICH: i32 = 1
    var a: i32 = 3
}

fn count(p: *Fwd<i32, i8>?) -> i32 {
    return if (p == &null) => (0) else => 1
}

fn main() -> i32 {
    var x: Fwd<*i32, i8>
    return (Fwd<*i32, i8>::WHICH - 1) + (x.a - 3) + count(&null)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
