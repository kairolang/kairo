// A target with no operating system and no runtime has only the handlers the
// program defines: every program there is an error at its entry point until
// it defines a `@handler(crash)` (the fix-it offers one), told where it can
// crash from when it can, required still when it cannot, since a fault has
// nothing else to end it. A runtime-linked or hosted target asks for none.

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
// RUN: { %kairo %s --type-check-only --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -DCRASHES 2>&1 || true; } | %FileCheck %s
// CHECK: handler_required.k:12:4: error [SC392E]: the program can crash, and this target has nothing to handle it: define a function marked '@handler(crash)'
// CHECK: fix-it:"{{.*}}handler_required.k":{12:1-12:1}:"@handler(crash){{.*}}fn on_crash(msg: *const u8, len: usize, code: i32) -> !
// CHECK: handler_required.k:14:16: note [SC392N]: the program can crash from here: it has an 'assert'
// CHECK-NOT: '@handler(oom)'
// CHECK-NOT: '@handler(signal)'
// RUN: { %kairo %s --type-check-only --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=UNREACH --implicit-check-not=SC392N
// UNREACH: handler_required.k:12:4: error [SC392E]: a program on this target must define a function marked '@handler(crash)': nothing else ends it when it crashes
// UNREACH: fix-it:"{{.*}}handler_required.k":{12:1-12:1}:"@handler(crash){{.*}}fn on_crash(msg: *const u8, len: usize, code: i32) -> !
// RUN: %kairo %s --type-check-only -DCRASHES 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: { %kairo %s --type-check-only --kernel-mode 2>&1 || true; } | %FileCheck %s --check-prefix=NONE --allow-empty
// NONE-NOT: SC392
