// A runtime array declared in a loop body gets OPT005R, once per declaration,
// and `-A OPT005R` turns it off.

import std::io::println

@no_inline fn len_of(x: usize) -> usize { return x }

fn loops(n: usize) {
    for i in 0..3 {
        var a: [i32; len_of(8)]
        println(f"{a.size()}")
    }

    var k: usize = 0
    while k < n {
        var b: [i32; n]
        k += b.size()
    }

    loop {
        var c = [0; n]
        println(f"{c.size()}")
        break
    }

    for i in 0..2 {
        for j in 0..2 {
            var d: [i32; n]
            println(f"{d.size()}")
        }
    }
}

fn quiet(n: usize) {
    var outside: [i32; n]
    const four: usize = 4
    var g = fn () |n| {
        var in_closure: [i32; n]
        println(f"{in_closure.size()}")
    }

    for i in 0..3 {
        var fixed:  [i32; 8]
        var folded: [i32; four]
        g()
        println(f"{fixed.size()} {folded.size()} {outside.size()}")
    }
}

fn main() -> i32 {
    loops(len_of(4))
    quiet(len_of(4))
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=OPT005R
// RUN: { %kairo %s --type-check-only -A OPT005R 2>&1 || true; } | %FileCheck %s --check-prefix=OFF --allow-empty
// CHECK: runtime_array_loop_remark.k:10:13: remark [OPT005R]: runtime array 'a' is allocated per iteration; it uses the heap when it does not fit
// CHECK: runtime_array_loop_remark.k:16:13: remark [OPT005R]: runtime array 'b'
// CHECK: runtime_array_loop_remark.k:21:13: remark [OPT005R]: runtime array 'c'
// CHECK: runtime_array_loop_remark.k:28:17: remark [OPT005R]: runtime array 'd'
// OFF-NOT: OPT005
