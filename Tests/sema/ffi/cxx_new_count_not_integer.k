// The count of `@cxx::new [T; n]` is a number of elements: a count that is
// not an integer is its own error, not the one for `delete` of a non-pointer.

fn make(f: f64) -> unsafe *i32 {
    return @cxx::new [i32; f]
}

fn make_ok(n: usize) -> unsafe *i32 {
    return @cxx::new [i32; n]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: cxx_new_count_not_integer.k:5:12: error [SC372E]: the count of '@cxx::new [T; n]' is an integer, not 'f64'
