// `typeof a == T` compares the Kairo types: `u64` is not `usize` and `*i32`
// is not `unsafe *i32`, also where the target has one type for the two. The
// branch that runs is the one the comparison selects, a `return` in it too

fn sizes(b: u64) -> i32 {
    eval if typeof b == usize {
        return 1
    } else {
        return 2
    }
}

fn signed_sizes(b: isize) -> i32 {
    var r = 0
    eval if typeof b == i64 {
        r += 1
    } else {
        r += 10
    }

    eval if typeof b != i64 {
        r += 100
    }

    eval if typeof b == isize && !(typeof b == i64) {
        r += 1000
    }

    return r
}

fn pointers(p: *i32) -> i32 {
    eval if typeof p == unsafe *i32 {
        return 1
    } else if typeof p == *i32 {
        return 2
    } else {
        return 3
    }
}

fn nested() -> i32 {
    var v: [u64] = [1]
    eval if typeof v == [usize] {
        return 1
    } else {
        return 2
    }
}

fn main() -> i32 {
    var n: i32 = 0
    if sizes(1) != 2 {
        return 1
    }

    if signed_sizes(1) != 1110 {
        return 2
    }

    if pointers(&n) != 2 {
        return 3
    }

    if nested() != 2 {
        return 4
    }

    const same: bool = eval typeof n == i32
    return if (same) => (0) else => 5
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|warning}}
// RUN: %t.exe
