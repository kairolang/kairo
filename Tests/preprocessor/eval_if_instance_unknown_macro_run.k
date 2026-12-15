// A generic function whose per-instance `eval if` holds an unknown macro
// builds and runs when no instance takes that branch. The branch is not
// read: it neither leaves a local unassigned nor misses a return, and
// what it declares with the macro is nobody's error.

import std::io::println

fn <T> returned(x: T) -> i32 {
    eval if sizeof T > 4 {
        return wide_only!(x)
    } else {
        return 1
    }
}

fn <T> assigned(x: T) -> i32 {
    var r: i32
    eval if typeof T == f64 {
        r = float_only!(x)
    } else {
        r = 2
    }

    return r
}

fn <T> made(x: T) -> i32 {
    eval if sizeof T == 2 {
        make_helper!(helper)
        return helper(x)
    }

    return 4
}

fn <T> nested(x: T) -> i32 {
    eval if sizeof T <= 4 {
        eval if typeof T == i64 {
            return never!()
        }

        return 8
    }

    return 0
}

fn main() -> i32 {
    println(
        f"{returned(1 as i32) + assigned(1 as i64) + made(1 as i32) + nested(1 as i32)}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 15
