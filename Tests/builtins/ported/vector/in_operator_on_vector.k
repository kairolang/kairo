//
// `x in v` (the containment operator) works on a vector and on a slice: the
// `op in (const self, const v: T)` that the slice declares in its `Eq`
// extension is not hidden at the call by the iteration `op in`.
// `v.contains(x)` is the same search under a method name.
//
//
// Cases from libc++ test/std/containers/sequences/vector/compare.pass.cpp
//   (membership of an element)

fn main() -> i32 {
    var v: [i32] = [1, 2, 3, 4, 5]
    var s: [i32;] = v
    var bad: i32 = 0
    if !(4 in s) {
        bad += 1
    }

    if !(4 in v) {
        bad += 1
    }

    if 9 in v {
        bad += 1
    }

    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
