// `@oom_handler`, `@crash_handler` and `@signal_handler` each stand on a free
// function defined here, with exactly the signature of its kind, and a
// program has one of each. Every other use is an error.

class Board {
    @oom_handler
    static fn oom(size: usize, align: usize) -> ! { while true { } }
}

@crash_handler
var counter: i32 = 0

@oom_handler(retry)
fn with_args(size: usize, align: usize) -> ! { while true { } }

@oom_handler
fn one_param(size: usize) -> ! { while true { } }

@oom_handler
fn wrong_result(size: usize, align: usize) -> i32 { return 0 }

@crash_handler
fn crash_returns(msg: *const u8, len: usize, code: i32) -> bool { return false }

@signal_handler
fn signal_types(msg: *const u8, len: usize, signal: usize) -> ! { while true { } }

@crash_handler
fn <T> generic(msg: *const u8, len: usize, code: i32) -> ! { while true { } }

@crash_handler
fn can_panic(msg: *const u8, len: usize, code: i32) panic -> ! { while true { } }

@oom_handler
@export("my_oom")
fn exported(size: usize, align: usize) -> bool { return false }

@oom_handler
fn first_oom(size: usize, align: usize) -> bool { return false }

@oom_handler
fn second_oom(size: usize, align: usize) -> ! { while true { } }

@signal_handler
fn good_signal(msg: *const u8, len: usize, signal: i32) -> ! { while true { } }

@crash_handler
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: handler_signature.k:6:5: error [SC143E]: '@oom_handler' applies only to a free function; a method cannot be called without its object
// CHECK-DAG: handler_signature.k:10:1: error [SC143E]: '@crash_handler' applies only to a free function{{$}}
// CHECK-DAG: handler_signature.k:13:1: error [SC144E]: '@oom_handler' takes no arguments
// CHECK-DAG: handler_signature.k:17:4: error [SC389E]: 'one_param' does not have the signature '@oom_handler' takes: 'fn one_param(size: usize, align: usize) -> !' (or '-> bool': true tries the allocation again)
// CHECK-DAG: handler_signature.k:16:1: note [SC389N]: '@oom_handler' is written here
// CHECK-DAG: fix-it:"{{.*}}handler_signature.k":{17:13-17:{{[0-9]+}}}:"(size: usize, align: usize) -> ! "
// CHECK-DAG: handler_signature.k:20:4: error [SC389E]: 'wrong_result' does not have the signature '@oom_handler' takes
// CHECK-DAG: handler_signature.k:23:4: error [SC389E]: 'crash_returns' does not have the signature '@crash_handler' takes: 'fn crash_returns(msg: *const u8, len: usize, code: i32) -> !'
// CHECK-DAG: handler_signature.k:26:4: error [SC389E]: 'signal_types' does not have the signature '@signal_handler' takes: 'fn signal_types(msg: *const u8, len: usize, signal: i32) -> !'
// CHECK-DAG: handler_signature.k:29:{{[0-9]+}}: error [SC389E]: generic function 'generic' cannot be a handler: a program has one, and a generic function is one per instance
// CHECK-DAG: handler_signature.k:32:{{[0-9]+}}: error [SC389E]: 'can_panic' can panic, so it cannot be a handler: nothing called it that a panic could be handed to
// CHECK-DAG: handler_signature.k:36:4: error [SC389E]: 'exported' is a handler and carries '@export': the handler is already its one C name
// CHECK-DAG: handler_signature.k:41:1: error [SC390E]: a program has one '@oom_handler', and 'first_oom' is it already
// CHECK-DAG: handler_signature.k:39:4: note [SC390N]: the first '@oom_handler' is here
// CHECK-DAG: handler_signature.k:47:1: error [SC143E]: '@crash_handler' does not apply to the program's entry point
// CHECK-NOT: handler_signature.k:4{{[45]}}:{{.*}}error
