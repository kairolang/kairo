// vec-stack (Optimize/VecStack.k) gives every function one frame budget of
// 256 bytes, counted in the attribute "kairo-vec-frame-bytes". Vectors are
// taken in the order of their first allocation; one whose block does not
// fit what is left is skipped and the next is tried. An [i32] block is 72
// bytes (an 8-byte header and 16 elements), a 48-byte element's 200, a
// 24-byte element's 104:
//
//   four_webs          four [i32] vectors: three placed, 216
//   mixed_sizes        blocks of 72, 200, 72 and 104 in that order: the
//                      200 is skipped, 248
//   three_and_inlined  three [i32] vectors plus an always-inline callee
//                      holding a fourth: the pass runs after inlining, so
//                      the callee's vector counts in this frame, 216
//   big_reserve        reserve(64) of i32 needs 264 bytes: the block keeps
//                      its default 16 elements, 72
//   recurse_four       a directly recursive function with four [i32]
//                      vectors: the same budget, 216

struct Wide {
    var a: i64
    var b: i64
    var c: i64
    var d: i64
    var e: i64
    var f: i64
}

struct Mid {
    var a: i64
    var b: i64
    var c: i64
}

@no_inline
fn four_webs(a: i32) -> i32 {
    var w: [i32] = [a, a + 1, a + 2]
    var x: [i32] = [a * 2, a * 3]
    var y: [i32] = [a + 10]
    var z: [i32] = [a + 20, a + 21, a + 22, a + 23]
    return w[2] + x[1] + y[0] + z[3]
}

@no_inline
fn mixed_sizes(a: i64) -> i64 {
    var p: [i32]  = [a as i32, 1, 2]
    var q: [Wide] = [Wide { a: a, b: 2, c: 3, d: 4, e: 5, f: 6 }]
    var r: [i32]  = [3, a as i32]
    var t: [Mid]  = [Mid { a: a, b: 7, c: 8 }]
    return ((p[0] + r[1]) as i64) + q[0].f + t[0].c
}

@always_inline
fn held_fourth(a: i32) -> i32 {
    var z: [i32] = [a + 20, a + 21, a + 22, a + 23]
    return z[3]
}

@no_inline
fn three_and_inlined(a: i32) -> i32 {
    var w: [i32] = [a, a + 1, a + 2]
    var x: [i32] = [a * 2, a * 3]
    var y: [i32] = [a + 10]
    return w[2] + x[1] + y[0] + held_fourth(a)
}

@no_inline
fn big_reserve(n: i32) -> i32 {
    var v: [i32]
    v.reserve(64)
    for var i: i32 = 0; i < n; ++i {
        v.push(i)
    }

    return v[0] + (v.size() as i32)
}

@no_inline
fn recurse_four(depth: i32) -> i32 {
    var w: [i32] = [depth, 1, 2]
    var x: [i32] = [depth * 2, 3]
    var y: [i32] = [depth + 10]
    var z: [i32] = [depth + 20, 4, 5, 6]
    if depth == 0 {
        return w[0] + x[1] + y[0] + z[3]
    }

    return recurse_four(depth - 1) + w[2] + z[0]
}

fn main() -> i32 {
    var s = four_webs(1) + three_and_inlined(1)
    s += big_reserve(3) + recurse_four(4)

    return if (s as i64) + mixed_sizes(2) > 0 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.o2
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.o2
// RUN: %FileCheck %s --check-prefix=FOUR < %t.o2/vec_stack_budget.ll
// RUN: %FileCheck %s --check-prefix=MIXED < %t.o2/vec_stack_budget.ll
// RUN: %FileCheck %s --check-prefix=INLINED < %t.o2/vec_stack_budget.ll
// RUN: %FileCheck %s --check-prefix=CALLEE < %t.o2/vec_stack_budget.ll
// RUN: %FileCheck %s --check-prefix=RESERVE < %t.o2/vec_stack_budget.ll
// RUN: %FileCheck %s --check-prefix=RECURSE < %t.o2/vec_stack_budget.ll

// FOUR: define {{.*}}@_ZN16vec_stack_budget9four_websEi({{.*}}#[[A:[0-9]+]]
// FOUR: attributes #[[A]] = {{{.*}}"kairo-vec-frame-bytes"="216"

// MIXED: define {{.*}}@_ZN16vec_stack_budget11mixed_sizesEl({{.*}}#[[A:[0-9]+]]
// MIXED: attributes #[[A]] = {{{.*}}"kairo-vec-frame-bytes"="248"

// INLINED: define {{.*}}@_ZN16vec_stack_budget17three_and_inlinedEi({{.*}}#[[A:[0-9]+]]
// INLINED: attributes #[[A]] = {{{.*}}"kairo-vec-frame-bytes"="216"

// CALLEE-LABEL: define {{.*}}@_ZN16vec_stack_budget17three_and_inlinedEi(
// CALLEE-NOT:   call {{.*}}@_ZN16vec_stack_budget11held_fourthEi(
// CALLEE:       {{^}}}

// RESERVE: define {{.*}}@_ZN16vec_stack_budget11big_reserveEi({{.*}}#[[A:[0-9]+]]
// RESERVE: attributes #[[A]] = {{{.*}}"kairo-vec-frame-bytes"="72"

// RECURSE: define {{.*}}@_ZN16vec_stack_budget12recurse_fourEi({{.*}}#[[A:[0-9]+]]
// RECURSE: attributes #[[A]] = {{{.*}}"kairo-vec-frame-bytes"="216"
