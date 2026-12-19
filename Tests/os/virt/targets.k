// aarch64 and riscv64 with no OS build the builtin library and the prelude:
// the os layer's stand-ins for the C library, compiler-rt's helpers and its
// runtime (heap, crash output, start code) take the C library's place, as
// on x86 with no OS: a program with no @handler(crash) gets the runtime's
// (SC392W, not SC392E). --image=virt is for those two arches only.

fn main() -> i32 {
    var v: [i32]
    v.push(3)
    return v[0]
}

// CLEAN-NOT: error
// RT: warning [SC392W]: the program defines no '@handler(crash)': when it crashes, the target's default handler runs
// X86: --image=virt is for aarch64 and riscv64 targets with no OS, and the target's arch is x86_64

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %s --target=aarch64-unknown-none-elf --type-check-only 2>&1 | %FileCheck %s --check-prefixes=CLEAN,RT
// RUN: %kairo %s --target=riscv64-unknown-none-elf --type-check-only 2>&1 | %FileCheck %s --check-prefixes=CLEAN,RT
// RUN: %kairo %s --target=aarch64-unknown-none-elf -c -o %t/a64.o 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: %kairo %s --target=riscv64-unknown-none-elf -c -o %t/rv64.o 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: %kairo %s --target=aarch64-unknown-none-elf --image=virt -o %t/a64 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: %kairo %s --target=riscv64-unknown-none-elf --image=virt -o %t/rv64 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: { %kairo %s --target=x86_64-unknown-none-elf --image=virt -o %t/x64 2>&1 || true; } | %FileCheck %s --check-prefix=X86
