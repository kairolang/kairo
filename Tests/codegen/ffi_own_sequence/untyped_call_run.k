// A call on a value that only an instance of a generic function types gives what
// the C++ function returned, by value or as the place itself, also where the
// class's namespace has an 'operator,' for any left operand

ffi "c++" import "inputs/chain.hh"

import std::io::println

fn <T> by_value(const h: chain_list::Holder<T>) -> i32 {
    return h.take().twin().twin().value()
}

fn <T> by_place(h: *chain_list::Holder<T>) -> i32 {
    h->set(30)
    h->ref().v += 1
    return h->ref().twin().value()
}

fn <T> kept(const h: chain_list::Holder<T>) -> i32 {
    var v = h.take().twin()
    return v.value()
}

fn main() -> i32 {
    var h = chain_list::Holder<chain_list::Item>(5)
    println(f"by value {by_value(h)}")
    println(f"kept {kept(h)}")
    println(f"by place {by_place(&h)}")
    println(f"ran {chain_list::take_runs()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      by value 7
// CHECK-NEXT: kept 6
// CHECK-NEXT: by place 32
// CHECK-NEXT: ran 0
