// One name declared in both branches of an `eval if`: a real function in
// one, an `@unavailable` signature in the other. The untaken branch is gone,
// so with HAS_DUP the program builds, links and runs; without it every use
// is an error naming the reason. An `@unavailable` function with a body that
// calls another, bodiless one is never emitted, so the link needs neither.

eval if defined!(HAS_DUP) {
    fn dup(x: i32) -> i32 { return x + 1 }
} else {
    @unavailable("this target has no dup")
    fn dup(x: i32) -> i32
}

@unavailable("no raw handle here")
fn raw_handle() -> i32

@unavailable("no raw handle here")
fn wrap_handle() -> i32 { return raw_handle() + 1 }

fn main() -> i32 {
    if dup(41) == 42 {
        return 0
    }

    return 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -DHAS_DUP -o %t.exe
// RUN: %t.exe
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=MISSING --implicit-check-not="error [" --implicit-check-not="warning ["
// MISSING: attr_unavailable_eval_if.k:21:8: error [SC396E]: 'dup' is unavailable: this target has no dup
// MISSING: attr_unavailable_eval_if.k:10:5: note [{{[A-Z0-9]+}}]: 'dup' was marked unavailable here
