// A builtin or std `priv` global has hidden visibility on ELF, on its
// definition and on every extern declaration of it. Each image links its own
// copy of the toolchain's objects, so hidden is safe there, and the address
// of such a global, plus any constant offset, is one pc-relative lea: no GOT
// load and no add at run time. The empty string's literal object is the
// case in point: an empty string points at its `b` field.
//
// A user's own `priv` global keeps default visibility, since a generic
// instantiated in another image can reach it.

pub fn fresh() -> string {
    var s: string
    return s
}

priv static mine: [u8; 8] = [0, 0, 0, 0, 0, 0, 0, 0]

pub fn mine_at() -> usize {
    unsafe {
        return ((unsafe &mine[1]) as unsafe *const u8) as usize
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-objdump, sysroot-x86_64-linux-musl
// RUN: { %kairo %s --target=x86_64-linux-musl -c --print-ir -o %t.ir.o 2>&1 || true; } > %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir
// RUN: %FileCheck %s --check-prefix=MINE < %t.ir
// IR: ::builtin::string::EmptyLit_ EMPTY __attribute{{(__)?}}((visibility("hidden"))) = ::builtin::string::EmptyLit_ {
// IR: CODEGEN C++: {{.*}}toolchain_priv_hidden.k
// IR: extern::builtin::string::EmptyLit_ EMPTY __attribute{{(__)?}}((visibility("hidden")));
// IR: unsigned char mine[8] = {
// MINE: extern unsigned char mine[8];
// MINE-NOT: mine[8] __attribute
//
// RUN: rm -f %t.o
// RUN: %kairo %s --target=x86_64-linux-musl -c -O2 -o %t.o
// RUN: %objdump -dr --no-show-raw-insn %t.o | %FileCheck %s --check-prefix=OBJ
// OBJ-LABEL: 21toolchain_priv_hidden5freshEv>:
// OBJ-NOT: GOTPCREL{{.*}}_ZN7builtin6string5EMPTYE
// OBJ: R_X86_64_PC32 _ZN7builtin6string5EMPTYE
// OBJ-LABEL: 21toolchain_priv_hidden7mine_atEv>:
// OBJ: R_X86_64_REX_GOTPCRELX _ZN{{.*}}21toolchain_priv_hidden4mineE
