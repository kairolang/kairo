// zst/partial_spec_header/app.k -- exit 56
// across a module boundary: store.k's primary and its `<U> Store<i32, U>`
// partial, each instantiated with a zero-sized argument from another file.
// Each instance holds the fields of the body selected for it; store's
// `--emit-headers` header carries the partial's own offset answer, and
// host.cc, compiled against the header alone, sees the sizes Kairo laid out.
import store::{
    Marker,
    Store,
}
fn <T, U> f(s: *Store<T, U>) -> i32 = s->tag()
fn main() -> i32 {
    if sizeof Store<Marker, i8> != 4 { return 1 }
    if sizeof Store<i32, Marker> != 8 { return 2 }
    var a = Store<Marker, i8>(Marker {}, 5)
    var b = Store<i32, Marker>(Marker {}, 6)
    return f(&a) * 10 + f(&b)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.h
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d --emit-headers=%t.h
// RUN: %t.exe; test $? -eq 56
// RUN: cat %t.h/store.hh | %FileCheck %s --check-prefix=HDR
// HDR: template<class U> class Store<signed int, U> {
// HDR: __kairo_zk(
// HDR-SAME: __kairo_zi<0>
// RUN: %clangxx -std=c++23 -fsyntax-only -I%t.h %S/host.cc
