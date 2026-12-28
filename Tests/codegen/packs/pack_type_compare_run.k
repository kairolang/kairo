// In a loop over a type pack `T == i32` asks for the type of the argument the
// loop is on; in a loop inside a loop, of the inner one's.

import std::io

fn <...T> count(...args: T) -> i32 {
    var n = 0
    eval for a in args {
        eval if T == i32 {
            n += a as i32
        } else if string == T {
            n += 100
        } else if T == i32? {
            n += 1000
        }
    }

    return n
}

fn <...T> others(...args: T) -> i32 {
    var n = 0
    eval for a in args {
        if T != i32 {
            n += 1
        }
    }

    return n
}

fn <F, ...T> like_first(first: F, ...rest: T) -> i32 {
    var n = 0
    eval for r in rest {
        eval if T == F {
            n += 1
        }
    }

    return n
}

fn <...T> square(...args: T) -> i32 {
    var n = 0
    eval for a in args {
        eval for b in args {
            eval if T == bool && typeof a == i32 {
                n += 1
            }

            eval if typeof a == T {
                n += 10
            }
        }
    }

    return n
}

fn main() -> i32 {
    var none: i32? = null
    io::println(f"{count(3, "s", 4, none, true)}")
    io::println(f"{others(3, "s", 4, true)}")
    io::println(f"{like_first(1, true, 2, "s", 3)}")
    io::println(f"{square(1, true, 2)}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1107
// CHECK-NEXT: 2
// CHECK-NEXT: 2
// CHECK-NEXT: 52
