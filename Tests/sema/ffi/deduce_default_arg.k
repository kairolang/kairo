// Deducing through an imported class template whose trailing parameter has a
// C++ default over the ones before it (`vector<T>` is `vector<T, allocator<T>>`).
// The defaulted argument is not deduced from: it is the default over the
// deduced arguments. Nested instances (`vector<vector<T>>`) and two instances
// with different arguments in one call each have their own default, and both
// deduce.

ffi "c++" import "vector"
ffi "c++" import "deduce_default_arg.h"

fn <T> nest(const v: cxx::std::vector<cxx::std::vector<T>>) -> usize {
    return v.size()
}

fn <T, U> two(const a: cxx::std::vector<T>, const b: cxx::std::vector<U>) -> usize {
    return a.size() + b.size()
}

fn <T> unbox(const b: Box<T>) -> T {
    return b.v
}

fn <T> unbox2(const b: Box<Box<T>>) -> T {
    return b.v.v
}

fn <T> id(const v: cxx::std::vector<T>) -> cxx::std::vector<T> {
    return v
}

fn <T> idnest(const v: cxx::std::vector<cxx::std::vector<T>>) -> cxx::std::vector<cxx::std::vector<T>> {
    return v
}

// Callers that are generic themselves: the argument's default is still the
// stand-in, and the result keeps it until the caller is instantiated.
fn <U> viaid(const x: cxx::std::vector<U>) -> i32 {
    var n = 0
    for e in id(x) {
        n += 1
    }

    return n
}

fn <U> vianest(const vv: cxx::std::vector<cxx::std::vector<U>>) -> usize {
    return idnest(vv).size() + nest(vv)
}

fn <U> viabox(const b: Box<U>) -> U {
    return unbox(b)
}

fn main() -> i32 {
    var vv: cxx::std::vector<cxx::std::vector<i32>>
    vv.push_back(cxx::std::vector<i32>())
    vv.push_back(cxx::std::vector<i32>())

    var x: cxx::std::vector<i32>
    x.push_back(1)
    var y: cxx::std::vector<f64>
    y.push_back(1.5)
    y.push_back(2.5)

    var b: Box<i32>
    b.v = 30
    var bb: Box<Box<i32>>
    bb.v.v = 4

    var n = nest(vv) + two(x, y) + nest<i32>(vv)
    var g = viaid(x) + (vianest(vv) as i32) + viabox(b)
    return (n as i32) + unbox(b) + unbox2(bb) + g
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 76
