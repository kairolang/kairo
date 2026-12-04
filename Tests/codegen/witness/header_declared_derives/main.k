// witness/header_declared_derives/main.k -- exit 7
// A declared conformance to an interface declares the interfaces it
// derives as well: `extend Flat impl Sub<i32>`, with `Sub<T> derives
// Container<T>`, puts Flat's Container<i32> specialization in lib's
// header beside its Sub<i32> one, and a generic `extend <E> Wrap<E> impl
// Sub<E>` puts a Container<E> partial beside its Sub<E> partial. A C++
// host bounded on Container then compiles, links and runs with them.
import lib

fn main() -> i32 {
    return lib::one(lib::Flat { x: 6 }) + lib::one(lib::Wrap<i32> { item: 0 })
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.h %t.hl %t.exe %t.host.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/m
// RUN: %t.exe; test $? -eq 7
// RUN: %kairo %S/lib.k -c --cache-dir %t.d/k --emit-headers=%t.hl
// RUN: cat %t.hl/lib.hh | %FileCheck %s --check-prefix=HDR
// HDR-DAG: template<class E> struct Container_witness<{{ ?}}::lib::Wrap<E>, E> {
// HDR-DAG: template<> struct Container_witness<{{ ?}}::lib::Flat, signed int> {
// RUN: %kairo %S/lib.k %S/host.cc --cxx-include %t.hl --cxx-flags=-std=c++23 -o %t.host.exe --cache-dir %t.d/k2
// RUN: %t.host.exe; test $? -eq 7
