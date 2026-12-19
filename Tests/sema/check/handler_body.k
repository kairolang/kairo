// What a handler's body may reach. It, and every Kairo function it calls,
// must not recurse and must not allocate; a crash inside a `@handler(crash)`
// runs it again, so it counts as recursion. A callee the compiler cannot
// read (a C function) is a warning the handler can silence for itself.

ffi "c" import "unistd.h"

fn spin() -> ! { while true { } }

fn bounce(n: i32) -> i32 {
    if n == 0 {
        return 0
    }

    return bounce(n - 1)
}

fn boxed() -> i32 {
    var *p = @create i32(7)
    var v  = *p
    @destroy p
    return v
}

@handler(oom)
fn on_oom(size: usize, align: usize) -> bool {
    var label = f"{size} bytes"
    boxed()
    bounce(3)
    return on_oom(size, align)
}

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    assert code != 0
    unsafe { _exit(code) }
}

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe { _exit(signal) }
}

fn main() -> i32 {
    spin()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: handler_body.k:27:{{[0-9]+}}: error [SC391E]: 'on_oom' is the program's '@handler(oom)' and allocates (it {{.*}}): a handler must not allocate
// CHECK-DAG: handler_body.k:28:5: error [SC391E]: 'on_oom' is the program's '@handler(oom)' and allocates (it uses '@cxx::new'): a handler must not allocate
// CHECK-DAG: handler_body.k:19:14: note [SC391N]: the call above reaches a function that uses '@cxx::new' here
// CHECK-DAG: handler_body.k:29:5: error [SC391E]: 'on_oom' is the program's '@handler(oom)' and reaches 'bounce', which calls itself: a handler must not recurse
// CHECK-DAG: handler_body.k:15:12: note [SC391N]: the call above reaches a function that calls 'bounce' here
// CHECK-DAG: handler_body.k:30:12: error [SC391E]: 'on_oom' is the program's '@handler(oom)' and calls itself: a handler must not recurse
// CHECK-DAG: handler_body.k:26:4: note [SC391N]: the '@handler(oom)' function is declared here
// CHECK-DAG: handler_body.k:35:5: error [SC391E]: 'on_crash' is the program's '@handler(crash)' and can crash (it has an 'assert'), which runs it again: a handler must not recurse
// CHECK-DAG: handler_body.k:36:{{[0-9]+}}: warning [SC391W]: 'on_crash' is the program's '@handler(crash)' and calls '_exit', which the compiler cannot see into: it must neither allocate nor come back to the handler
// The signal handler silences the warning for itself, and a hosted program
// is asked for no handler.
// CHECK-NOT: SC391
// CHECK-NOT: SC392
