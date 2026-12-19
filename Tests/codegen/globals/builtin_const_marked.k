// The builtin's own read-only tables are `const`, so each is hidden on ELF and
// an image reaches it by one pc-relative lea: the empty string's literal
// object (an empty string points at its `b` field), the formatter's digit
// pairs and the allocator's out-of-memory message.

pub fn fresh() -> string {
    var s: string
    return s
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-objdump, sysroot-x86_64-linux-musl
// RUN: { %kairo %s --target=x86_64-linux-musl -c --print-ir -o %t.ir.o 2>&1 || true; } > %t.ir
// RUN: %FileCheck %s --check-prefix=EMPTY < %t.ir
// RUN: %FileCheck %s --check-prefix=DIGITS < %t.ir
// RUN: %FileCheck %s --check-prefix=OOM < %t.ir
// EMPTY: extern::builtin::string::EmptyLit_ const EMPTY __attribute{{(__)?}}((visibility("hidden")));
// DIGITS: extern unsigned char const DIGIT_PAIRS[200] __attribute{{(__)?}}((visibility("hidden")));
// OOM: extern unsigned char const OOM_MSG[20] __attribute{{(__)?}}((visibility("hidden")));
// RUN: %kairo %s --target=x86_64-linux-musl -c -O2 -o %t.o
// RUN: %objdump -dr --no-show-raw-insn %t.o | %FileCheck %s --check-prefix=OBJ
// OBJ-LABEL: 20builtin_const_marked5freshEv>:
// OBJ-NOT: GOTPCREL{{.*}}_ZN7builtin6string5EMPTYE
// OBJ: R_X86_64_PC32 _ZN7builtin6string5EMPTYE
