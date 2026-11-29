// A slice's copy() is another view of the same elements. An owning vector
// is spelled `s.to_vec()` or `s as [T]`: both copy every element into a new
// `[T]`, from a `[T;]` and from a `[const T;]`, and writing to the vector
// leaves the slice's elements as they were.

import std::io

fn total(const xs: [i32]) -> i32 {
    var n = 0
    for x in xs {
        n += x
    }

    return n
}

fn main() -> i32 {
    var v: [i32]  = [1, 2, 3, 4]
    var s: [i32;] = v

    // copy() of a slice: a view, so a write through either is seen by both.
    var sc = s.copy()
    sc[0] = 10
    io::println(f"view {s[0]} {v[0]} {sc.size()}")

    // to_vec(): an independent owning copy.
    var tv = s.to_vec()
    tv[1] = 20
    tv.push(5)
    io::println(f"to_vec {tv.size()} {tv[1]} {s[1]} {v[1]}")

    // `as [T]`: the same owning copy.
    var av = s as [i32]
    av[2] = 30
    io::println(f"as {av.size()} {av[2]} {s[2]} {total(s as [i32])}")

    // From a const-element slice and a sub-slice.
    var cs: [const i32;] = v
    var cv               = cs as [i32]
    cv[3] = 40
    var part = s[1..3] as [i32]
    var ctv  = cs.to_vec()
    io::println(
        f"const {cv[3]} {cs[3]} part {part.size()} {part[0]} {ctv.size()}",
    )

    // Strings: each element is copied, so the vector's strings are its own.
    var words: [string]  = ["ab", "cd"]
    var ws:    [string;] = words
    var wv               = ws as [string]
    wv[0].push('!')
    io::println(f"strings {wv[0]} {ws[0]} {wv[1].is_static()}")

    // An empty slice gives an empty vector.
    var none = s[0..0] as [i32]
    io::println(f"empty {none.size()} {s[0..0].to_vec().size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      view 10 10 4
// CHECK-NEXT: to_vec 5 20 2 2
// CHECK-NEXT: as 4 30 3 19
// CHECK-NEXT: const 40 4 part 2 2 4
// CHECK-NEXT: strings ab! ab true
// CHECK-NEXT: empty 0 0
