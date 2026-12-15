// binary_search answers with the index of the first equal element or null,
// and insertion_point with where a value goes to keep the order: on an empty
// slice, one element, a run of equal elements, both ends, and strings.

import std::io

static fails: i32 = 0

fn ck(ok: bool, id: i32) {
    if !ok {
        io::println(f"FAIL {id}")
        fails += 1
    }
}

fn main() -> i32 {
    var   none: [i32]
    const e:    [const i32;] = none
    ck(e.binary_search(1) == null && e.insertion_point(1) == 0, 1)

    var   v: [i32]        = [1, 3, 3, 3, 7, 9]
    const s: [const i32;] = v
    ck((s.binary_search(3) ?? 99) == 1, 2)
    ck((s.binary_search(1) ?? 99) == 0 && (s.binary_search(9) ?? 99) == 5, 3)
    ck(
        s.binary_search(0) == null && s.binary_search(4) == null && s.binary_search(10) == null,
        4,
    )

    ck(
        s.insertion_point(0) == 0 && s.insertion_point(3) == 1 && s.insertion_point(4) == 4,
        5,
    )

    ck(s.insertion_point(9) == 5 && s.insertion_point(10) == 6, 6)
    ck(
        s[2..].insertion_point(3) == 0 && (s[2..].binary_search(7) ?? 99) == 2,
        7,
    )

    var hit? = s.binary_search(7)
    if hit? {
        ck(s[hit] == 7, 8)
    } else {
        ck(false, 8)
    }

    var   w:  [string]        = ["ant", "bee", "cat", "dog"]
    const sw: [const string;] = w
    ck(
        (sw.binary_search("cat") ?? 99) == 2 && sw.binary_search("cow") == null,
        9,
    )

    ck(sw.insertion_point("cow") == 3 && sw.insertion_point("") == 0, 10)

    // Every value against a linear scan.
    for var n: usize = 0; n <= 40; n += 1 {
        var big: [i32]
        for var i: usize = 0; i < n; i += 1 {
            big.push((i / 3 * 2) as i32)
        }

        const b: [const i32;] = big
        for var x: i32 = -1; x <= (n as i32); x += 1 {
            var want:   usize = 0
            var present       = false
            for var i: usize = 0; i < n; i += 1 {
                if b[i] < x {
                    want = i + 1
                }

                if b[i] == x {
                    present = true
                }
            }

            ck(b.insertion_point(x) == want, 20)
            var at? = b.binary_search(x)
            ck(at? == present, 21)
            if at? {
                ck(at == want, 22)
            }
        }
    }

    if fails == 0 {
        io::println("ok")
    }

    return fails
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines
// CHECK: ok
