// A handler stands at file scope: the build reads the program's files for
// the three attributes before it compiles any of them, and the library is
// compiled to call a handler only in a program that has one. An attribute
// inside an `eval if` is not read, so a handler whose branch is taken in a
// build that was not told is an error, never a function nothing calls. The
// build that takes the branch defines the kind's macro beside it.

fn spin() -> ! { while true { } }

eval if defined!(BARE) {
    @handler(crash)
    fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
        spin()
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -DBARE 2>&1 || true; } | %FileCheck %s
// CHECK: handler_conditional.k:12:8: error [SC389E]: 'on_crash' is a handler the build does not find: '@handler(crash)' is read at file scope only, not inside an 'eval if', so nothing would call it; write it at file scope, or build with -D__KAIRO_CRASH_HANDLER_SET__
// CHECK: handler_conditional.k:11:5: note [SC389N]: '@handler(crash)' is written here
// RUN: %kairo %s --type-check-only -DBARE -D__KAIRO_CRASH_HANDLER_SET__ 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error
// OK-NOT: SC389
