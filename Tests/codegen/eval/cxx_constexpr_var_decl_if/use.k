// A declaration-scope `eval if` reads a C++ `constexpr` variable of an ffi
// header as an `eval` constant: its integer or bool value is the one clang
// computed. The conditions stand at file scope, in a module body and in a
// class body, and the taken branch declares a generic that is called with its
// argument inferred.
ffi "c++" import "consts.h"

import std::io

eval if K_LIMIT > 3 {
    fn <T> keep(x: T) -> T {
        return x
    }

    fn pick() -> i32 {
        return 1
    }
} else {
    fn pick() -> i32 {
        return 2
    }
}

eval WIDE = K_LIMIT * 2
eval if WIDE == 10 && K_ON {
    fn wide() -> i32 {
        return 10
    }
} else {
    fn wide() -> i32 {
        return 0
    }
}

eval if K_NEG < 0 && !K_OFF && Limits::MAX == 8 {
    fn sign() -> i32 {
        return -1
    }
} else {
    fn sign() -> i32 {
        return 1
    }
}

module m {
    eval if K_ON {
        fn inner() -> i32 { return 7 }
    } else {
        fn inner() -> i32 { return 0 }
    }
}

class Holder {
    eval if K_LIMIT == 5 {
        pub var five: i32 = 5
    } else {
        pub var five: i32 = 0
    }
}

fn main() -> i32 {
    var h = Holder{}
    io::println(f"{keep(42)} {pick()} {wide()} {sign()} {m::inner()} {h.five}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 42 1 10 -1 7 5
