// A target with no operating system whose link takes a runtime has that
// runtime's defaults: a program that can run out of memory or crash, and
// defines no handler for it, is told the default is what runs. The warning
// has a code of its own, so a build can turn it off; a hosted target is
// never told.

fn main() -> i32 {
    var *p = @create i32(1)
    var v  = *p
    @destroy p
    assert v == 1
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --kernel-mode 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: handler_default_warn.k:7:4: warning [SC392W]: the program defines no '@handler(oom)': when it runs out of memory, the target's default handler runs
// CHECK-DAG: handler_default_warn.k:8:{{[0-9]+}}: note [SC392N]: the program can run out of memory from here{{$}}
// CHECK-DAG: handler_default_warn.k:7:4: warning [SC392W]: the program defines no '@handler(crash)': when it crashes, the target's default handler runs
// CHECK-NOT: '@handler(signal)'
// CHECK-NOT: error
// RUN: { %kairo %s --type-check-only --kernel-mode -A SC392 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: SC392
