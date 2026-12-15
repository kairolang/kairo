// The Windows x64 calling convention passes a one-word class as an integer,
// so there grow_bytes takes its `*u8?` buf as `ptrtoint` of the block. That
// integer is only compared and freed by grow_bytes, so vec-stack
// (Optimize/VecStack.k) places these vectors in the frame as it does where
// buf is a pointer:
//
//   literal    a list literal: one grow_bytes from the empty vector, then
//              one for each push the optimizer could not fold
//   push_loop  a push loop with a run-time count: growth past the block
//              calls vec_alloc_like
//
// and leaves `leaked` alone: its block's address, as an integer, goes
// somewhere other than grow_bytes.

@no_inline
fn literal(a: i32, b: i32, c: i32) -> i32 {
    var v: [i32] = [a, b, c]
    return v[0] + v[1] * v[2]
}

@no_inline
fn push_loop(n: i32) -> i32 {
    var v: [i32]
    for var i: i32 = 0; i < n; ++i {
        v.push(i * 3)
    }

    var s: i32 = 0
    for *x in v {
        s += *x
    }

    return s
}

@no_inline
fn leaked(a: i32) -> usize {
    var v: [i32] = [a, a + 1, a + 2]
    return (const &v[0]) as usize
}

fn main() -> i32 {
    var s = literal(2, 3, 4) + push_loop(40)
    return if s > 0 && leaked(1) != 0 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-windows-gnu --cache-dir %t.ir
// RUN: %FileCheck %s < %t.ir/vec_stack_windows_x64.ll

// CHECK-LABEL: define {{.*}}@_ZN21vec_stack_windows_x647literalEiii(
// CHECK:       alloca [9 x i64]
// CHECK:       call {{.*}}10grow_bytesE{{[^(]*}}(i64 {{.*}}!kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN21vec_stack_windows_x649push_loopEi(
// CHECK:       call {{.*}}14vec_alloc_likeEPhyyy(
// CHECK:       call {{.*}}10grow_bytesE{{[^(]*}}(i64 {{.*}}!kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN21vec_stack_windows_x646leakedEi(
// CHECK-NOT:   kairo.vec.placed
// CHECK:       {{^}}}
