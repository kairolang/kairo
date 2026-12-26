// One loop over a pack in another over the same pack: `typeof` of the outer
// loop's name is the outer argument's type.
fn <...T> pairs(...args: T) -> i32 {
    var n: i32 = 0
    eval for a in args {
        eval for b in args {
            eval if typeof a == typeof b { n += 1 }
            eval if typeof a == i32 { n += 10 }
            eval if typeof b != i32 { n += 100 }
        }
    }
    return n
}

fn main() -> i32 {
    if pairs(5, true) != 222 { return 1 }
    return if pairs(5, true, 7) == 465 => 0 else => 2
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
