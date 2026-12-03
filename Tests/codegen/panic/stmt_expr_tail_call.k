// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// A statement expression's value is its last expression. When that
// expression is a call that can panic, the call's result is the block's
// value and its panic goes to the enclosing handler, in an initializer, an
// argument, an `@create` operand and a `try` operand, with and without
// parentheses around the call. The call reads the block's own local, so it
// stays inside the block. A statement expression of type void still runs a
// panicking call at its end for effect only.
import std::io::println

struct Oops { var code: i32 }
class W {
    pub var n: i32 = 0
    fn W(self, n: i32) {
        self.n = n
    }
}

fn boom(c: bool, k: i32) panic(Oops) -> i32 {
    if c {
        panic Oops { code: 1 }
    }

    return 6 + k
}

var hits: i32 = 0
fn tick(c: bool) panic(Oops) {
    if c {
        panic Oops { code: 2 }
    }

    hits += 1
}

fn take(n: i32) -> i32 {
    return n
}

fn init_paren(c: bool) panic(Oops) -> i32 {
    var n: i32 = ({ var k = 1; (boom(c, k)); })
    return n
}

fn init_bare(c: bool) panic(Oops) -> i32 {
    var n: i32 = ({ var k = 1; boom(c, k); })
    return n + 1
}

fn arg(c: bool) panic(Oops) -> i32 {
    return take(({ var k = 1; (boom(c, k)); })) + 2
}

fn created(c: bool) panic(Oops) -> i32 {
    var *p = @create W(({ var k = 1; (boom(c, k)); }))
    var n  = p->n + 3
    @destroy p
    return n
}

fn effect(c: bool) panic(Oops) {
    ({ var k = 1; tick(c); })
}

fn run(c: bool, which: i32) -> i32 {
    try {
        match which {
            case 0 {
                return init_paren(c)
            } case 1 {
                return init_bare(c)
            } case 2 {
                return arg(c)
            } case 3 {
                return created(c)
            } default {
                effect(c)
                return hits
            }
        }
    } catch e: Oops {
        return -e.code
    }
}

fn main() -> i32 {
    for var w: i32 = 0; w < 5; ++w {
        println(f"{w}: ok {run(false, w)} panicked {run(true, w)}")
    }

    var v = try ({ var k = 1; boom(true, k); }) catch e: Oops => 40 + e.code
    println(f"try operand {v}")
    return 0
}

// CHECK: 0: ok 7 panicked -1
// CHECK-NEXT: 1: ok 8 panicked -1
// CHECK-NEXT: 2: ok 9 panicked -1
// CHECK-NEXT: 3: ok 10 panicked -1
// CHECK-NEXT: 4: ok 1 panicked -2
// CHECK-NEXT: try operand 41
