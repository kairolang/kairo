// The retired spellings are unknown attributes, each refused with the
// spelling that replaces it and a fix-it that writes it: `@allocator`,
// `@global_allocator` and `@handler(kind)`.

class Bump { }

@set_scoped_allocator(Bump)
fn on_fn() { }

fn on_block() {
    @set_scoped_allocator(Bump) { }
}

@set_global_allocator(Bump)
fn global_marked() { }

@oom_handler
fn on_oom(size: usize, align: usize) -> ! { while true { } }

@crash_handler
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! { while true { } }

@signal_handler
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! { while true { } }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: attr_retired_spellings.k:7:1: error [SC145E]: unknown attribute '@set_scoped_allocator': the attribute is spelled '@allocator'
// CHECK-DAG: fix-it:"{{.*}}attr_retired_spellings.k":{7:2-7:22}:"allocator"
// CHECK-DAG: attr_retired_spellings.k:11:5: error [SC145E]: unknown attribute '@set_scoped_allocator': the attribute is spelled '@allocator'
// CHECK-DAG: fix-it:"{{.*}}attr_retired_spellings.k":{11:6-11:26}:"allocator"
// CHECK-DAG: attr_retired_spellings.k:14:1: error [SC145E]: unknown attribute '@set_global_allocator': the attribute is spelled '@global_allocator'
// CHECK-DAG: fix-it:"{{.*}}attr_retired_spellings.k":{14:2-14:22}:"global_allocator"
// CHECK-DAG: attr_retired_spellings.k:17:1: error [SC145E]: unknown attribute '@oom_handler': the attribute is spelled '@handler(oom)'
// CHECK-DAG: fix-it:"{{.*}}attr_retired_spellings.k":{17:2-17:13}:"handler(oom)"
// CHECK-DAG: attr_retired_spellings.k:20:1: error [SC145E]: unknown attribute '@crash_handler': the attribute is spelled '@handler(crash)'
// CHECK-DAG: fix-it:"{{.*}}attr_retired_spellings.k":{20:2-20:15}:"handler(crash)"
// CHECK-DAG: attr_retired_spellings.k:23:1: error [SC145E]: unknown attribute '@signal_handler': the attribute is spelled '@handler(signal)'
// CHECK-DAG: fix-it:"{{.*}}attr_retired_spellings.k":{23:2-23:16}:"handler(signal)"
