eval fn three() -> usize = 3

fn f(const a: [i32; 3]) -> i32 { return 1 }
fn f(const a: [i32; three()]) -> i32 { return 2 }

fn main() -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    return f(a)
}

// `[i32; three()]` is `[i32; 3]`, so the second `f` redefines the first.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_fn_length_redefinition.k:4:1: error [R029E]: redefinition of 'f'
// CHECK-NEXT: eval_fn_length_redefinition.k:3:1: note [R029N]: previous definition of 'f' is here
