// A push loop over a vector vec-stack placed keeps one induction variable.
// The push compares the capacity with its counter just before a grow, so a
// plain load of the capacity through the vector's pointer in a grow arm
// folds into the counter once GVN runs again, as thin LTO's post-link
// pipeline does: 2 * i and i * 4 become induction variables, and the
// emptiness test becomes i == 0, which the loop peeler answers with two
// more instructions per push.
//
// IRF   the in-frame arm (vs.inframe) reads the capacity through the frame
//       block, and the doubling uses that load
// IRO   the not-in-frame arm (vs.other) reads it with a volatile load
// ASM   the same IR through a second -O3, as after thin LTO: the push loop
//       steps one register, with no lea or add

@no_inline
fn fill(reserve: bool) -> i32 {
    var v: [i32]
    if reserve {
        v.reserve(1000)
    }

    for var i: u64 = 0; i < 1000; i += 1 {
        v.push(i as i32)
    }

    return v[999]
}

fn main() -> i32 {
    return if fill(true) + fill(false) == 1998 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O3 --target=x86_64-linux-gnu --cache-dir %t.d
// RUN: %FileCheck %s --check-prefix=IRF < %t.d/vec_stack_push_ivs.ll
// RUN: %FileCheck %s --check-prefix=IRO < %t.d/vec_stack_push_ivs.ll
// RUN: %bundled_clang -O3 -S -x ir --target=x86_64-linux-gnu %t.d/vec_stack_push_ivs.ll -o %t.d/again.s
// RUN: %FileCheck %s --check-prefix=ASM < %t.d/again.s

// IRF-LABEL: define {{.*}}@_ZN{{[0-9]+}}vec_stack_push_ivs4fillEb(
// IRF:       vs.inframe{{[0-9]*}}:
// IRF-NEXT:  [[OLD:%[0-9a-z._]+]] = load i64, ptr
// IRF-NEXT:  shl i64 [[OLD]], 1

// IRO-LABEL: define {{.*}}@_ZN{{[0-9]+}}vec_stack_push_ivs4fillEb(
// IRO:       vs.other{{[0-9]*}}:
// IRO-NEXT:  load volatile i64, ptr

// ASM-LABEL: _ZN{{[0-9]+}}vec_stack_push_ivs4fillEb:
// ASM:       Inner Loop Header
// ASM-NOT:   {{leaq|addq}}
// ASM:       incq
// ASM-NOT:   {{incq|leaq|addq}}
// ASM:       jne
