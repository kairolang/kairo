// Overload sets where the overload that is better on one argument and worse on
// none does not decide the call. Each failing check returns its number.
//
//   - three overloads, two of which beat the non-generic one and tie each
//     other: the tiebreaks over all three pick the non-generic one
//   - a deleted overload does not take a call from one that can be made, nor
//     does a `T` that would copy an array
//   - a C++ `T &` overload does not take an argument written without `&` from
//     one that needs no marker

ffi "c++" import "./overload_by_argument_tie_run.hh"

fn <T> ring(x: T, y: i32?) -> i32 {
    return 1
}

fn ring(x: i32?, y: i32?) -> i32 {
    return 2
}

fn <T> ring(x: i32?, y: T) -> i32 {
    return 3
}

fn <T> gone(x: T, y: i32?) -> i32 = delete
fn gone(x: i32?, y: i32?) -> i32 {
    return 2
}

fn <T> list(x: T, y: i32?) -> i32 {
    return 1
}

fn list(x: [i32], y: i32?) -> i32 {
    return 2
}

fn <T> view(x: T, y: i32?) -> i32 {
    return 1
}

fn view(x: [i32;], y: i32?) -> i32 {
    return 2
}

fn main() -> i32 {
    var n: i32 = 1
    if ring(n, n) != 2 {
        return 1
    }

    if gone(n, n) != 2 {
        return 2
    }

    var b = Box<i32>()
    if fill(b, n) != 2 {
        return 3
    }

    if fill(&b, n) != 1 {
        return 4
    }

    var a: [i32; 2] = [1, 2]
    if list([1, 2], n) != 2 || view([1, 2], n) != 2 {
        return 5
    }

    if view(a, n) != 2 {
        return 6
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
