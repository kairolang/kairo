// XFAIL: *
// A vector and a slice of `void` hold only their length: push, pop, size,
// iteration, slicing and copy work as for any element type. Waits on the
// builtin generic machinery (the vector fill helper, the slice view)
// accepting `void` as the element.

fn main() -> i32 {
    var v: [void]
    v.push(())
    v.push(())
    v.push(())
    if v.size() != 3 { return 1 }

    var n = 0
    for const *x in v { n += 1 }
    if n != 3 { return 2 }

    var p = v.pop()
    if !p? || v.size() != 2 { return 3 }

    var s: [void;] = v[0..2]
    if s.size() != 2 { return 4 }

    var w = v.copy()
    if w.size() != 2 { return 5 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
