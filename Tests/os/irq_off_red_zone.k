// Reading the flags pushes a word. Inlined into a leaf function on
// x86_64 that push would land in the 128 bytes below the stack pointer the
// function keeps its locals in, so the read steps below them first.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf '#include <stdint.h>\n#include "x86_hz.h"\nuint64_t leaf(const uint64_t *p) {\n    volatile uint64_t a[4];\n    for (int i = 0; i < 4; ++i) a[i] = p[i];\n    uintptr_t f = os_x86_irq_off();\n    return a[0] + a[1] + a[2] + a[3] + f;\n}\n' > %t.d/leaf.c
// RUN: cd %t.d && %kcc -O2 -S -o - --target=x86_64-unknown-none-elf -ffreestanding -I %S/../../Lib/os/include leaf.c | %FileCheck %s
// CHECK-LABEL: leaf:
// CHECK: leaq -128(%rsp), %rsp
// CHECK-NEXT: pushfq
// CHECK-NEXT: popq
// CHECK-NEXT: leaq 128(%rsp), %rsp
// CHECK-NEXT: cli
