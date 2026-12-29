// In the branches of an `eval if` that compares types, an f-string that is
// right for the general type prints its text in the instance that takes it

import std::io::println

type List = [i32]

fn <T> show(const v: T) -> string {
    eval if T == i32 {
        return f"int {v}"
    } else eval if typeof v == List {
        return f"list {v}"
    } else {
        const inner = f"<{v}>"
        return f"other {f"{inner}"} {"end"}"
    }
}

fn <T> before(const v: T) -> string {
    const head = f"[{v}]"
    eval if T == bool {
        return f"{head} bool"
    }

    return f"{head} rest"
}

fn main() -> i32 {
    var xs: [i32] = [300, 70000]
    println(show(7))
    println(show(xs))
    println(show(true))
    println(before(false))
    println(before(2.5))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: int 7
// CHECK-NEXT: list [300, 70000]
// CHECK-NEXT: other <true> end
// CHECK-NEXT: [false] bool
// CHECK-NEXT: [2.5] rest
