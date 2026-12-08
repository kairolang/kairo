// `@init_priority(N)` stands on a variable at file or module scope that is
// not `thread` or `eval`, with one integer literal from 401 to 65534 in a
// program. 400 and below order Kairo's libraries' globals, which
// initialize before any of the program's; 65535 is the default.

@init_priority(400)
var at_library_tier: i32 = 1

@init_priority(65535)
var at_default: i32 = 1

@init_priority(0)
var zero: i32 = 1

@init_priority(size)
var named: i32 = 1

@init_priority
var bare: i32 = 1

@init_priority(1000)
thread per_thread: i32 = 1

@init_priority(1000)
fn not_a_variable() -> i32 { return 1 }

class Holder {
    @init_priority(1000)
    var field: i32 = 1
}

fn body() -> i32 {
    @init_priority(1000)
    var local: i32 = 1
    return local
}

@init_priority(401)
var lowest: i32 = 1

@init_priority(65534)
var highest: i32 = 1

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: init_priority_errors.k:6:16: error [SC395E]: init priority 400 is out of range: a program's is from 401 to 65534; 400 and below order the libraries' globals, which initialize first
// CHECK-DAG: fix-it:"{{.*}}init_priority_errors.k":{6:16-6:19}:"401"
// CHECK-DAG: init_priority_errors.k:9:16: error [SC395E]: init priority 65535 is out of range: a program's is from 401 to 65534
// CHECK-DAG: fix-it:"{{.*}}init_priority_errors.k":{9:16-9:21}:"65534"
// CHECK-DAG: init_priority_errors.k:12:16: error [SC395E]: init priority 0 is out of range
// CHECK-DAG: init_priority_errors.k:15:16: error [SC144E]: '@init_priority' takes one integer literal, the priority: '@init_priority(1000)'
// CHECK-DAG: init_priority_errors.k:18:1: error [SC144E]: '@init_priority' takes one integer literal, the priority: '@init_priority(1000)'
// CHECK-DAG: init_priority_errors.k:21:1: error [SC143E]: '@init_priority' applies only to a variable at file or module scope that is not 'thread' or 'eval'
// CHECK-DAG: init_priority_errors.k:24:1: error [SC143E]: '@init_priority' applies only to a variable at file or module scope
// CHECK-DAG: init_priority_errors.k:28:5: error [SC143E]: '@init_priority' applies only to a variable at file or module scope
// CHECK-DAG: init_priority_errors.k:33:5: error [SC143E]: '@init_priority' applies only to a variable at file or module scope
// CHECK-NOT: init_priority_errors.k:3{{[89]}}:
// CHECK-NOT: init_priority_errors.k:4{{[0-9]}}:
