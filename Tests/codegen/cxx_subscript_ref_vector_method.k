// A C++ subscript that returns `V&` (a map's `m[k]`) names the V it refers
// to: a method of V is called on it directly, an extension member of a
// Kairo vector (`push`, `size`) included, and the call writes through the
// reference into the map's own slot.

ffi "c++" import "cxx_subscript_ref_vector_method.h";

fn main() -> i32 {
    var m: Slots<u64, [u32]>
    m[1].push(2)
    m[1].push(5)
    m[3].push(9)
    var n = m[1].size() + m[3].size() + m[0].size()
    var s = m[1][0] + m[1][1] + m[3][0]
    // 3 elements, 2 + 5 + 9
    return if (n == 3 && s == 16) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
