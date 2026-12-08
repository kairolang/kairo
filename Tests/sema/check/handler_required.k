// A target with no operating system and no runtime to end a failing program
// has only the handlers the program defines. A program that can crash is
// then an error at its entry point until it defines a `@crash_handler`, and
// the fix-it offers one. A program that reaches no crash needs none, and a
// hosted target asks for none.

fn check(n: i32) -> i32 {
    assert n > 0
    return n
}

fn main() -> i32 {
    eval if defined!(CRASHES) {
        return check(1)
    } else {
        return 0
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --freestanding -DCRASHES 2>&1 || true; } | %FileCheck %s
// CHECK: handler_required.k:12:4: error [SC392E]: the program can crash, and this target has nothing to handle it: define a function marked '@crash_handler'
// CHECK: handler_required.k:14:16: note [SC392N]: the program can crash from here: it has an 'assert'
// CHECK: fix-it:"{{.*}}handler_required.k":{12:1-12:1}:"@crash_handler{{.*}}fn on_crash(msg: *const u8, len: usize, code: i32) -> !
// CHECK-NOT: '@oom_handler'
// CHECK-NOT: '@signal_handler'
// RUN: %kairo %s --type-check-only --freestanding 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s --type-check-only -DCRASHES 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// NONE-NOT: SC392
