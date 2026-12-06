// `pub import cxx::std::vector as Vec` re-exports what it binds, `Vec`, as
// a `pub ffi import` re-exports the header's names. The file's `cxx` root
// is not re-exported: `cxx::std` exists only in a file that imports a C++
// header itself.
import cxxvec

fn main() -> i32 {
    var v: cxxvec::Vec<i32>
    v.push_back(4)
    return (v.size() as i32) - 1
}

fn no_root() -> usize {
    var w: cxxvec::cxx::std::vector<i32>
    return w.size()
}

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: cxx_reexport.k:14:20: error [R025E]: no type named 'cxx' in 'cxxvec'
