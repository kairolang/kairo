// A header's `struct shape` and the module `shape` each have a type `Bad`.
// They are two error types with two ids: one set holds both, and each `catch`
// arm runs for its own. An id over the bare path would be one for the two.
ffi "c++" import "shape.hh" as hdr

import shape

fn risky(k: i32) panic(shape::Bad, hdr::shape::Bad) -> i32 {
    if k == 1 {
        panic shape::Bad { n: 10 }
    }

    if k == 2 {
        panic hdr::make_bad(20)
    }

    return k
}

fn main() -> i32 {
    var a = try risky(1) catch e: shape::Bad => e.n catch e: hdr::shape::Bad => 100 + e.n
    var b = try risky(2) catch e: shape::Bad => 100 + e.n catch e: hdr::shape::Bad => e.n
    var c = try risky(3) catch => 0
    return a + b + c // 10 + 20 + 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/type_id_cxx_twin --cxx-include %S/inputs/type_id_cxx_twin -o %t.exe
// RUN: %t.exe; test $? -eq 33
