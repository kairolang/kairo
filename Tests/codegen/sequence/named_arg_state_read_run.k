// Named arguments run left to right as written, whatever parameter they
// name. A plain read of state (a global, a local whose address escaped) must
// see what an effect written before it did, and must not see what an effect
// written after it does, once the call is put back in parameter order.

var g: i32 = 1

fn setg() -> i32 { g = 10; return 2 }
fn bump(@inout n: i32) -> i32 { n += 5; return 3 }
fn f(a: i32, b: i32) -> i32 { return a * 100 + b }
fn d(a: i32 = setg(), b: i32) -> i32 { return a * 100 + b }
fn chk(c: bool) -> i32 { if c { return 1 } return 0 }

// effect first in source, read moved ahead of it: reads 10
fn read_after() -> i32 { g = 1; return f(b: setg(), a: g) }
// read first in source, effect moved ahead of it: reads 1
fn read_before() -> i32 { g = 1; return f(b: g, a: setg()) }
// a local an @inout argument reaches is state too: reads 6
fn escaped() -> i32 { var n = 1; return f(b: bump(&n), a: n) }
// a default runs after every explicit argument: reads 1, then writes
fn default_last() -> i32 { g = 1; return d(b: g) }
// a local nothing else reaches stays unbound
fn free_local() -> i32 { var y = 7; return f(b: setg(), a: y) }

fn main() -> i32 {
    var n = chk(read_after() == 1002)
    n += chk(read_before() == 201)
    n += chk(escaped() == 603)
    n += chk(default_last() == 201)
    n += chk(free_local() == 702)
    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// The state read is bound in source order beside the effect; the
// state-free local is not. Anchored on this file's section, the last.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR: CODEGEN C++: {{.*}}named_arg_state_read_run.k
// IR-LABEL: read_after() noexcept {
// IR: __kairo_carg{{[0-9]+}} = {{.*}}setg();
// IR-NEXT: __kairo_carg{{[0-9]+}} = {{.*}}::g;
// IR-LABEL: read_before() noexcept {
// IR: __kairo_carg{{[0-9]+}} = {{.*}}::g;
// IR-NEXT: __kairo_carg{{[0-9]+}} = {{.*}}setg();
// IR-LABEL: free_local() noexcept {
// IR-NOT: __kairo_carg
// IR: int main() noexcept

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 5
