ffi "c++" import "vector"
ffi "c++" import "inputs/plain.h"

class Bag {
    pub var n: i32 = 3
    fn Bag(self) = default
}

fn main() -> i32 {
    var b = Bag()
    return count_of(b)
}

// --- lit wiring ---
// The header a precompiled header ends on keeps its place: plain.h is the
// last file of the build's one header parse when a larger header comes
// first, and its template error is still placed at the Kairo call, as when
// it is the only header (missing_member.k) or under -fno-shared-header-set.
// RUN: rm -rf %t.d %t.e
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="in instantiation of"
// RUN: { %kairo %s -o %t.exe --cache-dir %t.e -fno-shared-header-set 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="in instantiation of"
//
// CHECK: missing_member_header_last.k:11:12: error [CL002E]: instantiating function template specialization 'count_of<missing_member_header_last::Bag>' here does not compile in C++: no member named 'count' in 'missing_member_header_last::Bag'
// CHECK-NEXT: plain.h:3:{{[0-9]+}}: note [I900N]: the C++ error is here, in the template's body
