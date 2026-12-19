// `-x kairo - --type-check-only` checks the module read from standard input,
// and an empty standard input is an empty module.

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// REQUIRES: shell
// RUN: %kairo -x kairo - --type-check-only < %s
// RUN: %kairo -x kairo - --type-check-only < /dev/null
// RUN: { %kairo -x kairo - --type-check-only --print-sema < %s 2>&1 || true; } | %FileCheck %s
// CHECK: main
