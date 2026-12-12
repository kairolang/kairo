// With debug info on, every instruction vec-stack (Optimize/VecStack.k)
// adds takes the line of the site it rewrites: a call with no line in a
// function with debug info fails the verifier. Placed vectors under -g
// build, run, and the spill's call carries a !dbg.

import std::io::println

@no_inline
fn literal(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    return v[0] + v[2]
}

@no_inline
fn push_loop(n: i32) -> i32 {
    var v: [i32]
    for var i: i32 = 0; i < n; ++i {
        v.push(i)
    }

    var s: i32 = 0
    for *x in v {
        s += *x
    }

    return s
}

fn main() -> i32 {
    println(f"debug_info {literal(4)} {push_loop(3)} {push_loop(40)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.ir && rm -f %t.exe
// RUN: %kairo %s -g -O2 -o %t.exe && %t.exe | %FileCheck %s --check-prefix=OUT
// RUN: %kairo %s -g --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s < %t.ir/vec_stack_debug_info.ll
// RUN: %FileCheck %s --check-prefix=DBG < %t.ir/vec_stack_debug_info.ll

// OUT: debug_info 10 3 780

// CHECK-LABEL: define {{.*}}@_ZN20vec_stack_debug_info7literalEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN20vec_stack_debug_info9push_loopEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// DBG-LABEL: define {{.*}}@_ZN20vec_stack_debug_info9push_loopEi(
// DBG:       call {{.*}}@_ZN7builtin10containers6vector14vec_alloc_likeEPhmmm({{.*}}!dbg !{{[0-9]+}}
// DBG:       {{^}}}
