// `__kairo_unwind_fn_types__` is defined: the compiler reads `@unwind(never)` on a
// function type, and a library that also builds without it picks the spelling by
// the macro.

eval if defined!(__kairo_unwind_fn_types__) {
    type Alloc = @unwind(never) unsafe fn(usize) -> usize
} else {
    type Alloc = i32
}

fn twice(n: usize) -> usize {
    return n * 2
}

fn main() -> i32 {
    var f: Alloc = twice
    return unsafe f(21) as i32 - 42
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}
