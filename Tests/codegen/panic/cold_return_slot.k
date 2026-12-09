// `return g()` where g is `@cold_path` and returns the same panic result:
// g builds into a temporary, never into the caller's result. The result is
// 48 bytes, so it is returned through memory; handed down, the storage of a
// caller that inlines `fast` would escape into g, and every store the hot
// path makes into it (the whole Ok payload, read or not) would stay.
struct Big {
    var a: u64
    var b: u64
    var c: u64
    var d: u64
    var e: u64
}

struct Oops {
    var code: i32
}

var gate: u8 = 0

@cold_path
@no_inline
fn slow(x: u64) panic(Oops) -> Big {
    if x == 0 {
        panic Oops { code: 1 }
    }

    return Big { a: x, b: x, c: x, d: x, e: x }
}

@always_inline
fn fast(x: u64) panic(Oops) -> Big {
    if gate != 2 {
        return slow(x)
    }

    return Big { a: x + 1, b: x * 3, c: x * 5, d: x * 7, e: x * 9 }
}

@no_inline
fn first(x: u64) panic(Oops) -> u64 {
    return fast(x).a
}

fn main() -> i32 {
    try {
        return first(4) as i32
    } catch e: Oops {
        return e.code
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-x86_64, host-linux
// RUN: rm -f %t.ll %t.exe
// RUN: %kairo %s -O2 --emit llvm-ir -o %t.ll
// RUN: %FileCheck %s < %t.ll
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe; test $? -eq 4
// In `first`, slow's result is a temporary, not first's own panic result.
// CHECK-LABEL: define {{.*}}@_ZN{{[0-9]+}}cold_return_slot5firstEm(
// CHECK: call void @_ZN{{[0-9]+}}cold_return_slot4slowEm(
// CHECK-SAME: sret({{[^)]*}}) align 8 %{{[a-z]}}
// CHECK-LABEL: define
