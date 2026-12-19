// `return g()` of a panic result, in a function inlined into a caller: the
// arm that calls g returns g's result as it is, so the backend jumps to g.
// The hot arm builds its result from its parts, and the merge of the two used
// to take g's result apart and put it back through one phi per word, which
// left the call a call: every value the arm still needed stayed live across
// it. In `caller`, the call of `slow` is followed by the return of its result
// and by nothing else.
struct Oops {
    var code: u64
}

struct Gone { }

struct Busy {
    var n: i32
}

@cold_path
@no_inline
fn slow(x: u64, r: i64) panic(Oops, Gone, Busy) -> u64 {
    if x == 107 {
        panic Oops { code: x }
    }

    if x == 108 {
        panic Gone {}
    }

    if x == 109 {
        panic Busy { n: 3 }
    }

    return x * 3 + (r as u64)
}

@always_inline
inline fn fast(x: u64) panic(Oops, Gone, Busy) -> u64 {
    const r = (x + 1) as i64
    @likely
    if (r as u64) < 100 {
        return r as u64
    }

    return slow(x, r)
}

@no_inline
fn caller(x: u64) panic(Oops, Gone, Busy) -> u64 {
    return fast(x)
}

fn main() -> i32 {
    var a = try caller(5) catch => 1000
    var b = try caller(200) catch => 1000
    var c = try caller(107) catch e: Oops => e.code catch => 1000
    var d = try caller(108) catch e: Gone => 55 catch => 1000
    var g = try caller(109) catch e: Busy => (e.n as u64) catch => 1000
    if a != 6 {
        return 1
    }

    if b != 801 {
        return 2
    }

    if c != 107 {
        return 3
    }

    if d != 55 {
        return 4
    }

    if g != 3 {
        return 5
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-x86_64, host-linux
// RUN: rm -f %t.ll %t.exe %t.off.exe
// RUN: %kairo %s -O2 --emit llvm-ir -o %t.ll
// RUN: %FileCheck %s < %t.ll
// RUN: %kairo %s -O2 -S -o %t.s
// RUN: %FileCheck --check-prefix=ASM %s < %t.s
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe
// RUN: %kairo %s -O2 --disable-kairo-pass=ret-forward -o %t.off.exe
// RUN: %t.off.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe
// The result of the call is never taken apart: no extractvalue, no phi per word.
// CHECK-LABEL: define {{.*}}@_ZN{{.*}}cold_forward_tail_call6callerEm(
// CHECK-NOT:   phi i64
// CHECK:       tail call { i64, i64 } @_ZN{{.*}}cold_forward_tail_call4slowEml(
// CHECK-NOT:   extractvalue
// CHECK-NOT:   phi i64
// CHECK-LABEL: define {{.*}}@_ZN{{.*}}cold_forward_tail_call4mainEv(
// The arm jumps to slow: no call, no frame.
// ASM-LABEL: {{^}}_ZN{{.*}}cold_forward_tail_call6callerEm:
// ASM-NOT:   callq
// ASM:       jmp {{.*}}cold_forward_tail_call4slowEml{{.*}}# TAILCALL
