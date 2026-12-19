// Freestanding has no console, so std::io does not exist there: each of its functions is
// unavailable with the reason (SC396E at the use), never a failure at run time. The std root
// still loads, so a program that names only its c_char builds.
// (inputs/io_tiers_print.k, inputs/io_tiers_root_only.k)

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only --target riscv64-unknown-none-elf -A SC392 %S/inputs/io_tiers_print.k 2>&1 || true; } | %FileCheck %s
// RUN: %kairo --type-check-only --target riscv64-unknown-none-elf -A SC392 %S/inputs/io_tiers_root_only.k 2>&1 | %FileCheck --allow-empty --check-prefix=ROOT %s
// CHECK-DAG: error [SC396E]: 'println' is unavailable: std::io does not exist on freestanding: a bare machine has no console, so the program has no standard output
// CHECK-DAG: error [SC396E]: 'print' is unavailable: std::io does not exist on freestanding: a bare machine has no console, so the program has no standard output
// CHECK-DAG: error [SC396E]: 'eprintln' is unavailable: std::io does not exist on freestanding: a bare machine has no console, so the program has no standard error
// CHECK-DAG: error [SC396E]: 'flush' is unavailable: std::io does not exist on freestanding: a bare machine has no console, so there is no C stdio to flush
// ROOT-NOT: {{error|warning}}
