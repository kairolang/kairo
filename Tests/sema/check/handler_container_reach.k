// What reaches the out-of-memory path from the entry point, on a target
// with no operating system: a vector that grows does, as `@create` does, so
// the program is told there that it defines no `@oom_handler`. With an
// `@oom_handler` that may return (`-> bool`: false goes on to the default,
// which crashes) the same allocation is where the program can crash, and it
// is told it defines no `@crash_handler`; one that never returns asks for
// nothing more.
//
// The two handlers stand inside an `eval if`, so each build that takes one
// says so with the kind's macro (handler_conditional.k).

eval if defined!(RETRY) {
    @oom_handler
    fn on_oom(size: usize, align: usize) -> bool {
        return false
    }
} else if defined!(HALT) {
    @oom_handler
    fn on_oom(size: usize, align: usize) -> ! {
        while true { }
    }
}

fn main() -> i32 {
    var v: [i32]
    v.push(1)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --kernel-mode 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: handler_container_reach.k:24:4: warning [SC392W]: the program defines no '@oom_handler': when it runs out of memory, the target's default handler runs
// CHECK-DAG: handler_container_reach.k:26:{{[0-9]+}}: note [SC392N]: the program can run out of memory from here{{$}}
// RUN: { %kairo %s --type-check-only --kernel-mode -DRETRY -D__KAIRO_OOM_HANDLER_SET__ 2>&1 || true; } | %FileCheck %s --check-prefix=RETRY
// RETRY-NOT: defines no '@oom_handler'
// RETRY: handler_container_reach.k:24:4: warning [SC392W]: the program defines no '@crash_handler': when it crashes, the target's default handler runs
// RETRY: handler_container_reach.k:26:{{[0-9]+}}: note [SC392N]: the program can crash from here: an allocation fails, '@oom_handler' returns false, and the default out-of-memory path crashes
// RUN: { %kairo %s --type-check-only --kernel-mode -DHALT -D__KAIRO_OOM_HANDLER_SET__ 2>&1 || true; } | %FileCheck %s --check-prefix=HALT --allow-empty
// HALT-NOT: defines no '@oom_handler'
// HALT-NOT: an allocation fails
