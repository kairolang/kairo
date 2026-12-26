// A head without its arguments gives the same numbers wherever the braces stand: a
// returned value, an argument, a default, a list element, an arm.

import std::io::println

fn <T> same(t: T) -> T {
    return t
}

struct <T> Pick { var v: T; var k: i32 }
struct <T> Pick<*T> { var v: *T; var k: i64 }
struct <T> Whole { var v: T; var k: i64 }
struct Holds { var g: Whole<i32> = Whole { v: 1, k: same(3) + 2147483647 } }

fn returned(y: *i32, n: i32) -> Pick<*i32> {
    return Pick { v: y, k: same(3) + (if n > 3 => 2147483647 else => 1) }
}

fn <T> passed(const w: Whole<T>) -> i64 {
    return w.k
}

fn defaulted(const w: Whole<i32> = Whole { v: 1, k: same(3) + 2147483647 }) -> i64 {
    return w.k
}

fn main() -> i32 {
    var n      = 5
    var y: i32 = 3
    println(f"returned {returned(&y, n).k}")
    println(
        f"passed {passed(Whole { v: 1, k: same(3) + (if n > 3 => 2147483647 else => 1) })}",
    )

    var through = same(
        Whole { v: 1, k: same(3) + (if n > 3 => 2147483647 else => 1) },
    )

    println(f"through {through.k}")
    println(f"defaulted {defaulted()}")
    var holds = Holds { }
    println(f"field default {holds.g.k}")
    var row = [Pick { v: &y, k: same(3) + (if n > 3 => 2147483647 else => 1) }]
    println(f"element {row[0].k}")
    var arm = if n > 3 => Pick { v: &y, k: same(3) + (if n > 3 => 2147483647 else => 1) }
              else => Pick { v: &y, k: 1 }
    println(f"arm {arm.k}")
    var case_arm = match n {
        case 5 => Pick { v: &y, k: same(3) + (if n > 3 => 2147483647 else => 1) }
        default => Pick { v: &y, k: 1 }
    }

    println(f"match arm {case_arm.k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      returned 2147483650
// OUT-NEXT: passed 2147483650
// OUT-NEXT: through 2147483650
// OUT-NEXT: defaulted 2147483650
// OUT-NEXT: field default 2147483650
// OUT-NEXT: element 2147483650
// OUT-NEXT: arm 2147483650
// OUT-NEXT: match arm 2147483650
