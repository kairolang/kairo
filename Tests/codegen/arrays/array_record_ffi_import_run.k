// A C pointer to an array (`int (*)[2]`), read from an imported function's
// result or an imported struct field, is a Kairo `*[i32; 2]`: indexed,
// iterated, compared, cast, held in a list and passed to a Kairo function.
// A Kairo pointer written into the field is the one C reads.

ffi "c" import "array_record_ffi_import.h"

import std::io

fn first(p: *[i32; 2]) -> i32 {
    return (*p)[0]
}

fn main() -> i32 {
    unsafe {
        var unsafe *p = arf_get()
        var        s  = (*p)[1]
        for var e in *arf_get() {
            s += e
        }

        var a: [i32; 2] = [10, 20]
        var h           = arf_holder { p: unsafe &a, n: 0 }
        for var e in *h.p {
            s += e
        }

        io::println(f"reads {s}")

        var b: [i32; 2] = [30, 40]
        h.p = unsafe &b
        io::println(
            f"field {(*h.p)[0]} {arf_sum(unsafe &h)} {arf_first(h.p)} {h.p == unsafe &b}",
        )

        io::println(
            f"cast {first(h.p as *[i32; 2])} {first(arf_get() as *[i32; 2])}",
        )

        var ps: [unsafe *[i32; 2]]
        ps.push(h.p)
        ps.push(arf_get())
        io::println(f"list {(*ps[0])[1]} {(*ps[1])[0]}")
        return 0
    }
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      reads 41
// CHECK-NEXT: field 30 70 30 true
// CHECK-NEXT: cast 30 3
// CHECK-NEXT: list 40 3
