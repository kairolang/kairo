// A branch under `eval if typeof T == X` is each instance's to check: a use
// of T that a bound would have to grant (building one, an operator) is no
// error there and compiles for the instances that take the branch.

struct Data { pub var v: i32 = 5 }

fn <T> built() -> T {
    eval if typeof T == i32 {
        return 4
    } else {
        return T{}
    }
}

fn <T> same(x: T, y: T) -> bool {
    eval if typeof T == bool {
        return false
    } else {
        return x == y
    }
}

fn main() -> i32 {
    var d = built<Data>()
    var n = built<i32>() + d.v
    if same(7 as i64, 7 as i64) && !same(true, true) {
        n += 20
    }

    return n
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 29
