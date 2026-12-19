// A loop that writes a module static gets OPT004R; a local counter does not.
static fails: i32 = 0
static total: i32 = 0
const static_const: i32 = 3

fn bad(i: i32) -> bool { return i % 3 == 0 }

fn counts(n: i32) {
    for var i: i32 = 0; i < n; ++i {
        if bad(i) {
            fails += 1
        }
    }
}

fn nested(n: i32) {
    var i: i32 = 0
    while i < n {
        for var j: i32 = 0; j < n; ++j {
            total++
            fails = fails + 1
        }
        ++i
    }
}

fn local(n: i32) -> i32 {
    var c: i32 = 0
    for var i: i32 = 0; i < n; ++i {
        if bad(i) {
            c += 1
        }
    }
    fails = fails + c
    return c
}

fn outside(n: i32) {
    total = n
}

fn main() -> i32 {
    counts(10)
    nested(3)
    outside(4)
    return local(10) + static_const
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: static_loop_write.k:11:13: remark [OPT004R]: this loop writes the static 'fails'; LLVM cannot keep it in a register or vectorise the loop
// DIAG: static_loop_write.k:20:13: remark [OPT004R]: this loop writes the static 'total'; LLVM cannot keep it in a register or vectorise the loop
// DIAG-NOT: remark
