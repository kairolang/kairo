// A declaration-scope `eval if` on a `typeof` comparison is decided once
// types are resolved, as one on `sizeof` is: at file scope and in
// a class, through a type alias and an `eval` constant.

type Word = i64

struct Rec { var a: i32 }

eval WIDE: bool = typeof Word == i64

eval if typeof Word == i64 {
    fn pick() -> i32 { return 1 }
} else {
    fn pick() -> i32 { return 100 }
}

eval if typeof(Word) == typeof(i32) || !WIDE {
    fn other() -> i32 { return 100 }
} else if typeof Rec != Word && typeof Rec == typeof Rec {
    fn other() -> i32 { return 2 }
}

class Holder {
    eval if typeof Word != i64 {
        var v: i32 = 100
    } else {
        var v: i32 = 4
    }
}

fn main() -> i32 {
    return if (pick() + other() + Holder().v == 7) => (0) else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
