// A builtin or std global that is `const` or `eval`, at any visibility short
// of `pub`, has hidden visibility on ELF, on its definition and on every
// extern declaration of it. Each image links its own copy of the toolchain's
// objects, and a global nothing writes can have one copy per image unseen;
// its address, plus any constant offset, is then one pc-relative lea: no GOT
// load and no add at run time. The empty string's literal object is the case
// in point: an empty string points at its `b` field.
//
// A mutable toolchain global keeps default visibility, so the dynamic linker
// binds every image of a process to one copy of it: the empty table block
// (its seed is written once) and the freestanding arena.
//
// A user's own global keeps default visibility whatever it is, since a
// generic instantiated in another image can reach it.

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

priv static const THEIRS: [u8; 8] = [1, 2, 3, 4, 5, 6, 7, 8]

pub fn theirs_at() -> usize {
    unsafe {
        return ((&THEIRS[1]) as unsafe *const u8) as usize
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-objdump, sysroot-x86_64-linux-musl
// RUN: { %kairo %s --target=x86_64-linux-musl -c --print-ir -o %t.ir.o 2>&1 || true; } > %t.ir
// RUN: %FileCheck %s --check-prefix=PAIRS < %t.ir
// RUN: %FileCheck %s --check-prefix=POW10 < %t.ir
// RUN: %FileCheck %s --check-prefix=EVAL < %t.ir
// RUN: %FileCheck %s --check-prefix=EMPTY < %t.ir
// RUN: %FileCheck %s --check-prefix=DIGITS < %t.ir
// RUN: %FileCheck %s --check-prefix=OOM < %t.ir
// RUN: %FileCheck %s --check-prefix=MUT < %t.ir
// RUN: %FileCheck %s --check-prefix=USER < %t.ir
// PAIRS: extern unsigned char const NUMTEXT_DIGIT_PAIRS[200] __attribute{{(__)?}}((visibility("hidden")));
// PAIRS: unsigned char const NUMTEXT_DIGIT_PAIRS[200] __attribute{{(__)?}}((visibility("hidden"))) = {
// POW10: extern unsigned long const NUMTEXT_POW10[1334] __attribute{{(__)?}}((visibility("hidden")));
// POW10: unsigned long const NUMTEXT_POW10[1334] __attribute{{(__)?}}((visibility("hidden"))) = {
// EVAL: unsigned char const RT_EMPTY __attribute{{(__)?}}((visibility("hidden"))) = 0xFF;
// EMPTY: extern::builtin::string::EmptyLit_ const EMPTY __attribute{{(__)?}}((visibility("hidden")));
// EMPTY: ::builtin::string::EmptyLit_ const EMPTY __attribute{{(__)?}}((visibility("hidden"))) = ::builtin::string::EmptyLit_ {
// DIGITS: extern unsigned char const DIGIT_PAIRS[200] __attribute{{(__)?}}((visibility("hidden")));
// DIGITS: unsigned char const DIGIT_PAIRS[200] __attribute{{(__)?}}((visibility("hidden"))) = {
// OOM: extern unsigned char const OOM_MSG[20] __attribute{{(__)?}}((visibility("hidden")));
// OOM: unsigned char const OOM_MSG[20] __attribute{{(__)?}}((visibility("hidden"))) = {
// MUT-NOT: RT_EMPTY_BLOCK[10] __attribute
// MUT-NOT: arena_mem[65536] __attribute
// MUT-NOT: {{mine|THEIRS}}[8] __attribute
// USER: CODEGEN C++: {{.*}}toolchain_const_hidden.k
// USER: extern unsigned char mine[8];
// USER: extern unsigned char const THEIRS[8];
// USER: unsigned char mine[8] = {
// USER: unsigned char const THEIRS[8] = {
//
// RUN: rm -f %t.o
// RUN: %kairo %s --target=x86_64-linux-musl -c -O2 -o %t.o
// RUN: %objdump -dr --no-show-raw-insn %t.o | %FileCheck %s --check-prefix=OBJ
// OBJ-LABEL: 22toolchain_const_hidden5freshEv>:
// OBJ-NOT: GOTPCREL{{.*}}_ZN7builtin6string5EMPTYE
// OBJ: R_X86_64_PC32 _ZN7builtin6string5EMPTYE
// OBJ-LABEL: 22toolchain_const_hidden7mine_atEv>:
// OBJ: R_X86_64_REX_GOTPCRELX _ZN{{.*}}22toolchain_const_hidden4mineE
