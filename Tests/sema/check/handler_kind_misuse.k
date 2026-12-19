// `@handler` takes one kind: oom, crash or signal. No kind, a word that is
// no kind, two kinds, a kind that is not a word, a second `@handler` on one
// function and a `@handler` on a non-function are errors.

@handler
fn no_kind(size: usize, align: usize) -> ! { while true { } }

@handler(retry)
fn unknown_kind(size: usize, align: usize) -> ! { while true { } }

@handler(oom, crash)
fn two_kinds(size: usize, align: usize) -> ! { while true { } }

@handler("oom")
fn string_kind(size: usize, align: usize) -> ! { while true { } }

@handler(signal)
@handler(crash)
fn two_attrs(msg: *const u8, len: usize, signal: i32) -> ! { while true { } }

@handler(oom)
var counter: i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: handler_kind_misuse.k:5:1: error [SC144E]: '@handler' takes the kind of handler: oom, crash or signal
// CHECK-DAG: handler_kind_misuse.k:8:10: error [SC144E]: 'retry' is not a kind of handler: oom, crash or signal
// CHECK-DAG: handler_kind_misuse.k:11:15: error [SC144E]: '@handler' takes one kind, and a function is the handler of one: oom, crash or signal
// CHECK-DAG: handler_kind_misuse.k:14:1: error [SC144E]: '@handler' takes its kind as a word: oom, crash or signal
// CHECK-DAG: handler_kind_misuse.k:18:1: error [SC389E]: 'two_attrs' carries more than one '@handler': a function is the handler of one kind
// CHECK-DAG: handler_kind_misuse.k:18:1: note [SC389N]: '@handler(crash)' is written here
// CHECK-DAG: handler_kind_misuse.k:21:1: error [SC143E]: '@handler(oom)' applies only to a free function{{$}}
