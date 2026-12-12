// A generator's body is a coroutine: before its split vec-stack
// (Optimize/VecStack.k) leaves it alone, and after it a vector live across
// a yield sits in the coroutine frame, which is memory the pass does not
// follow. No vector in the generator is placed: its ramp, resume and
// destroy functions hold no !kairo.vec.placed. plain_sum, the same vector
// in a plain function, is placed.

@no_inline
fn plain_sum(n: i32) -> i32 {
    var v: [i32] = [n, n + 1, n + 2]
    var s: i32   = 0
    for *x in v {
        s += *x
    }

    return s
}

fn count_up(n: i32) -> yield i32 {
    var v: [i32] = [n, n + 1, n + 2]
    for *x in v {
        yield *x
    }
}

fn main() -> i32 {
    var s: i32 = 0
    for x in count_up(3) {
        s += x
    }

    return if s + plain_sum(3) == 24 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.o2
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.o2
// RUN: %FileCheck %s --check-prefix=PLAIN < %t.o2/vec_stack_coroutine.ll
// RUN: %FileCheck %s --check-prefix=RAMP < %t.o2/vec_stack_coroutine.ll
// RUN: %FileCheck %s --check-prefix=RESUME < %t.o2/vec_stack_coroutine.ll
// RUN: %FileCheck %s --check-prefix=DESTROY < %t.o2/vec_stack_coroutine.ll

// PLAIN-LABEL: define {{.*}}@_ZN19vec_stack_coroutine9plain_sumEi(
// PLAIN:       !kairo.vec.placed

// RAMP:     define {{.*}}@_ZN19vec_stack_coroutine8count_upEi(
// RAMP-NOT: !kairo.vec.placed
// RAMP:     {{^}}}

// RESUME:     define {{.*}}@_ZN19vec_stack_coroutine8count_upEi.resume(
// RESUME-NOT: !kairo.vec.placed
// RESUME:     {{^}}}

// DESTROY:     define {{.*}}@_ZN19vec_stack_coroutine8count_upEi.destroy(
// DESTROY-NOT: !kairo.vec.placed
// DESTROY:     {{^}}}
