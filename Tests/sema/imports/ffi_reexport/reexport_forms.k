// The import forms over a re-exporting ffi import, as over a Kairo
// `pub import`: a wildcard takes the header's names with the module's own,
// a symbol path walks into them, and a brace list names them.
import pubkos::*
import pubkos::kos::f as kf
import pubkos::{top as t2, KP as Point}
import aliased::kh::kos::f as hf

fn main() -> i32 {
    var p: Point = Point()
    p.x = 1
    var e: KE = KE_A
    var sum = kos::f() + top() + kv + ((e as u32) as i32) + p.x
    sum += kf() + t2() + hf()
    return sum - 30
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S && %kairo %s -o %t.exe
// RUN: %t.exe
