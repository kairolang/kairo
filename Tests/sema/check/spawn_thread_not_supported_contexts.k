// `spawn e` and the `thread e` expression have no lowering, so every one is
// SC116E at its keyword wherever it sits: a field or global initializer, a
// default argument, a generic body, a closure, an f-string hole, the operand
// of another one, a class's own `op spawn`, and the spawn of an `async`
// function. A site the gate misses reaches codegen and is an internal error
// there, and that site's check line below goes missing.

fn work() -> i32 {
    return 1
}

fn some_async_fn() async -> i32 {
    return 2
}

class Holder {
    var f: Future<i32> = spawn work()
}

class Q {
    fn op spawn(self) -> i32 {
        return 3
    }
}

var global_task = spawn work()

fn with_default(t: Future<i32> = thread work()) -> i32 {
    return 0
}

fn <T> generic_body(x: T) -> T {
    var t = thread work()
    return x
}

fn main() -> i32 {
    var fut = spawn some_async_fn()
    await fut
    var f = fn() -> i32 {
        spawn work()
        return 0
    }

    var s      = f"{spawn work()}"
    var nested = spawn thread work()
    var q      = Q()
    var via_op = spawn q
    return generic_body(0)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="I003E"
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="I003E"
// RUN: test ! -e %t.exe
// CHECK: spawn_thread_not_supported_contexts.k:17:26: error [SC116E]: a 'spawn' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:26:19: error [SC116E]: a 'spawn' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:28:34: error [SC116E]: a 'thread' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:33:13: error [SC116E]: a 'thread' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:38:15: error [SC116E]: a 'spawn' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:41:9: error [SC116E]: a 'spawn' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:45:21: error [SC116E]: a 'spawn' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:46:18: error [SC116E]: a 'spawn' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:46:24: error [SC116E]: a 'thread' expression is not yet supported
// CHECK: spawn_thread_not_supported_contexts.k:48:18: error [SC116E]: a 'spawn' expression is not yet supported
