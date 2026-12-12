// A program built at -O4 (full LTO) and -O3 (thin LTO) computes what it does
// at -O0: same output, same exit code. It leans on what link-time
// optimization reorders or merges across files: the library's initializers
// running before the program's, globals initialized in order, the runtime's
// allocator under strings, vectors and maps, a raised error caught in
// another function, float formatting from the library's tables, and an
// unused function that the link drops.

import std::io

var squares: [i32] = make_squares(8)
var label: string = f"squares {squares.size()}"

fn make_squares(n: i32) -> [i32] {
    var t: [i32]
    for i in 0..n {
        t.push(i * i)
    }

    return t
}

fn parse_or(const s: string, d: i32) -> i32 {
    return try s.try_parse<i32>() catch e: ParseError => d
}

pub fn never_called(x: i32) -> i32 {
    var s = 0
    for i in 0..x {
        s += i * 13
    }

    return s
}

fn main() -> i32 {
    io::println(label)
    var sum = 0
    for *v in squares {
        sum += *v
    }

    io::println(f"sum {sum}")

    var counts: {string: i32}
    for *w in ["kiwi", "fig", "kiwi", "plum", "fig", "kiwi"] {
        counts[*w] += 1
    }

    io::println(f"kiwi {counts["kiwi"]} fig {counts["fig"]} plum {counts["plum"]}")
    io::println(f"parsed {parse_or("41", 0) + 1} {parse_or("x", -5)}")

    var x: f64 = 0.1
    var acc: f64 = 0.0
    for i in 0..10 {
        acc += x
    }

    io::println(f"float {acc} {1.0 / 3.0}")
    return sum % 9
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 -o %t.d/o0 --cache-dir %t.d/c0
// RUN: %t.d/o0 > %t.d/o0.txt; echo "exit $?" >> %t.d/o0.txt
// RUN: %FileCheck %s --input-file=%t.d/o0.txt
// RUN: %kairo %s -O3 -o %t.d/o3 --cache-dir %t.d/c3
// RUN: %t.d/o3 > %t.d/o3.txt; echo "exit $?" >> %t.d/o3.txt
// RUN: diff %t.d/o0.txt %t.d/o3.txt
// RUN: %kairo %s -O4 -o %t.d/o4 --cache-dir %t.d/c4
// RUN: %t.d/o4 > %t.d/o4.txt; echo "exit $?" >> %t.d/o4.txt
// RUN: diff %t.d/o0.txt %t.d/o4.txt
// CHECK:      squares 8
// CHECK-NEXT: sum 140
// CHECK-NEXT: kiwi 3 fig 2 plum 1
// CHECK-NEXT: parsed 42 -5
// CHECK-NEXT: float 0.9999999999999999 0.3333333333333333
// CHECK-NEXT: exit 5
