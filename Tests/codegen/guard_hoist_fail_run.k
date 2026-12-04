// Both arms of merge's `if` store `arr[k]`, so above -O0 guard-hoist
// (Optimize/GuardHoist.k) tests that store's bounds check once, ahead of
// the `if`. A store out of bounds still fails with its index and length,
// whichever arm makes it, at -O0 and at -O2, and an in-bounds merge
// stores what it did.
//
// The executable's name picks the case. guard_then: [1, 3, 5] and
// [2, 4, 6] into two slots, the third store (k = 2) comes from the left
// run, the arm taken when temp[i] <= temp[j]. guard_else: [2, 4, 6] and
// [1, 3, 5], the third store comes from the right run. guard_ok: six
// slots; the loop stops when the left run is used up, so the last slot
// keeps its 0.

import std::env
import std::io

@no_inline
fn merge(arr: [i32;], temp: [i32;], mid: usize, right: usize) {
    var i: usize = 0
    var j        = mid + 1
    var k: usize = 0
    while i <= mid && j <= right {
        if temp[i] <= temp[j] {
            arr[k] = temp[i]
            i += 1
        } else {
            arr[k] = temp[j]
            j += 1
        }

        k += 1
    }
}

fn main() -> i32 {
    var exe       = env::exe_path()
    var t:  [i32] = [1, 3, 5, 2, 4, 6]
    if "guard_else" in exe {
        t = [2, 4, 6, 1, 3, 5]
    }

    var n:  usize  = if "guard_ok" in exe => 6 else => 2
    var a          = [i32]::filled(n, 0)
    var sa: [i32;] = a[..]
    var st: [i32;] = t[..]
    merge(sa, st, 2, 5)
    for x in a {
        io::println(f"{x}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O2 -o %t.d/guard_then.exe --cache-dir %t.d/c2
// RUN: %kairo %s -O2 -o %t.d/guard_else.exe --cache-dir %t.d/c2
// RUN: %kairo %s -O2 -o %t.d/guard_ok.exe --cache-dir %t.d/c2
// RUN: %kairo %s -O0 -o %t.d/guard_then_o0.exe --cache-dir %t.d/c0
// RUN: %kairo %s -O0 -o %t.d/guard_else_o0.exe --cache-dir %t.d/c0
// RUN: not --crash %t.d/guard_then.exe 2>&1 | %FileCheck %s --check-prefix=FAIL
// RUN: not --crash %t.d/guard_else.exe 2>&1 | %FileCheck %s --check-prefix=FAIL
// RUN: not --crash %t.d/guard_then_o0.exe 2>&1 | %FileCheck %s --check-prefix=FAIL
// RUN: not --crash %t.d/guard_else_o0.exe 2>&1 | %FileCheck %s --check-prefix=FAIL
// RUN: %t.d/guard_ok.exe | %FileCheck %s --check-prefix=OK
// FAIL: index 2 is out of bounds for length 2
// OK:      1
// OK-NEXT: 2
// OK-NEXT: 3
// OK-NEXT: 4
// OK-NEXT: 5
// OK-NEXT: 0
