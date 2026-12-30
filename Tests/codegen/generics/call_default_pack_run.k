// A generic parameter's default beside a parameter pack, in calls written in a
// generic body: the pack is deduced from the arguments and the default is
// still the function's own.
//
// XFAIL: *
// The backend has no spelling for a call that writes the arguments ahead of a
// pack and leaves the pack to be deduced, so the call is SC063E.

fn <T, U = i16, ...R> head(x: *T, ...rest: R) -> usize = sizeof(U)

fn <T> none(x: *T) -> usize = head(x)
fn <T> one(x: *T) -> usize = head(x, 1 as i64)
fn <T> two(x: *T, y: T) -> usize = head(x, y, 2 as u8)

fn main() -> i32 {
    var b: u8 = 1
    if head(&b, b) != 2 {
        return 1
    }

    if none(&b) != 2 {
        return 2
    }

    if one(&b) != 2 {
        return 3
    }

    if two(&b, b) != 2 {
        return 4
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: %t.exe
// CHECK-NOT: warning
// CHECK-NOT: error
