// `@handler(oom)`, `@handler(crash)` and `@handler(signal)` each stand on a free
// function defined here, with exactly the signature of its kind, and a
// program has one of each. Every other use is an error.

class Board {
    @handler(oom)
    static fn oom(size: usize, align: usize) -> ! { while true { } }
}

@handler(crash)
var counter: i32 = 0

@handler(oom, retry)
fn with_args(size: usize, align: usize) -> ! { while true { } }

@handler(oom)
fn one_param(size: usize) -> ! { while true { } }

@handler(oom)
fn wrong_result(size: usize, align: usize) -> i32 { return 0 }

@handler(crash)
fn crash_returns(msg: *const u8, len: usize, code: i32) -> bool { return false }

@handler(signal)
fn signal_types(msg: *const u8, len: usize, signal: usize) -> ! { while true { } }

@handler(crash)
fn <T> generic(msg: *const u8, len: usize, code: i32) -> ! { while true { } }

@handler(crash)
fn can_panic(msg: *const u8, len: usize, code: i32) panic -> ! { while true { } }

@handler(oom)
@export("my_oom")
fn exported(size: usize, align: usize) -> bool { return false }

@handler(oom)
fn first_oom(size: usize, align: usize) -> bool { return false }

@handler(oom)
fn second_oom(size: usize, align: usize) -> ! { while true { } }

@handler(signal)
fn good_signal(msg: *const u8, len: usize, signal: i32) -> ! { while true { } }

@handler(crash)
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: handler_signature.k:6:5: error [SC143E]: '@handler(oom)' applies only to a free function; a method cannot be called without its object
// CHECK-DAG: handler_signature.k:10:1: error [SC143E]: '@handler(crash)' applies only to a free function{{$}}
// CHECK-DAG: handler_signature.k:13:15: error [SC144E]: '@handler' takes one kind, and a function is the handler of one: oom, crash or signal
// CHECK-DAG: handler_signature.k:17:4: error [SC389E]: 'one_param' does not have the signature '@handler(oom)' takes: 'fn one_param(size: usize, align: usize) -> !' (or '-> bool': true tries the allocation again)
// CHECK-DAG: handler_signature.k:16:1: note [SC389N]: '@handler(oom)' is written here
// CHECK-DAG: fix-it:"{{.*}}handler_signature.k":{17:13-17:{{[0-9]+}}}:"(size: usize, align: usize) -> ! "
// CHECK-DAG: handler_signature.k:20:4: error [SC389E]: 'wrong_result' does not have the signature '@handler(oom)' takes
// CHECK-DAG: handler_signature.k:23:4: error [SC389E]: 'crash_returns' does not have the signature '@handler(crash)' takes: 'fn crash_returns(msg: *const u8, len: usize, code: i32) -> !'
// CHECK-DAG: handler_signature.k:26:4: error [SC389E]: 'signal_types' does not have the signature '@handler(signal)' takes: 'fn signal_types(msg: *const u8, len: usize, signal: i32) -> !'
// CHECK-DAG: handler_signature.k:29:{{[0-9]+}}: error [SC389E]: generic function 'generic' cannot be a handler: a program has one, and a generic function is one per instance
// CHECK-DAG: handler_signature.k:32:{{[0-9]+}}: error [SC389E]: 'can_panic' can panic, so it cannot be a handler: nothing called it that a panic could be handed to
// CHECK-DAG: handler_signature.k:36:4: error [SC389E]: 'exported' is a handler and carries '@export': the handler is already its one C name
// CHECK-DAG: handler_signature.k:41:1: error [SC390E]: a program has one '@handler(oom)', and 'first_oom' is it already
// CHECK-DAG: handler_signature.k:39:4: note [SC390N]: the first '@handler(oom)' is here
// CHECK-DAG: handler_signature.k:47:1: error [SC143E]: '@handler(crash)' does not apply to the program's entry point
// CHECK-NOT: handler_signature.k:4{{[45]}}:{{.*}}error
