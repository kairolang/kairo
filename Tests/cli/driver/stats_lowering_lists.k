// A lowering gathers a new node's list in scratch that is freed with the
// builder: the file's arena keeps the list alone. --print-stats shows what each
// lowering left there. A list of more than 16 elements takes a second slab of
// the scratch, and keeps its elements and their order.

import std::io::println

fn letters(a: i32,
           b: i32,
           c: i32,
           d: i32,
           e: i32,
           f: i32,
           g: i32,
           h: i32,
           i: i32,
           j: i32,
           k: i32,
           l: i32,
           m: i32,
           n: i32,
           o: i32,
           p: i32,
           q: i32,
           r: i32,
           s: i32,
           t: i32) -> string {
    return f"{a} {b} {c} {d} {e} {f} {g} {h} {i} {j} {k} {l} {m} {n} {o} {p} {q} {r} {s} {t}"
}

fn joined(...xs: i32) -> string {
    var s = ""
    for x in xs {
        s = f"{s}{x},"
    }

    return s
}

fn main() -> i32 {
    // the arguments are put back in parameter order
    println(
        letters(
            t: 20,
            s: 19,
            r: 18,
            q: 17,
            p: 16,
            o: 15,
            n: 14,
            m: 13,
            l: 12,
            k: 11,
            j: 10,
            i: 9,
            h: 8,
            g: 7,
            f: 6,
            e: 5,
            d: 4,
            c: 3,
            b: 2,
            a: 1,
        ),
    )

    println(
        joined(
            1,
            2,
            3,
            4,
            5,
            6,
            7,
            8,
            9,
            10,
            11,
            12,
            13,
            14,
            15,
            16,
            17,
            18,
            19,
            20,
            21,
            22,
            23,
            24,
            25,
            26,
            27,
            28,
            29,
            30,
            31,
            32,
            33,
            34,
            35,
        ),
    )

    var xs:  [i32] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18]
    var text       = ""
    for x in xs {
        text = f"{text}{x}."
    }

    println(text)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=ORDER --match-full-lines
// ORDER:      1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20
// ORDER-NEXT: 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,
// ORDER-NEXT: 1.2.3.4.5.6.7.8.9.10.11.12.13.14.15.16.17.18.

// 400 calls of 3 arguments each: their lists are 24 bytes each, their scratch would be 320.
// One thread, so that no other file's lowering is counted.
// RUN: python3 -c "print('fn pick(a: i32, b: i32, c: i32) -> i32 { return a }\nfn main() -> i32 {\n    var s: i32 = 0\n' + '    s += pick(c: 1, b: 2, a: 3)\n' * 400 + '    return 0\n}')" > %t.k
// RUN: %kairo %t.k --type-check-only --threads=1 --print-stats 2>&1 | %FileCheck %s --check-prefix=STATS
// STATS: [stats] mem: arena live bytes:
// STATS: stage L:CallLowering: ast arena +
// STATS-NOT: stage L:CallLowering: ast arena +{{[0-9][0-9][0-9][0-9][0-9][0-9]+}} B
