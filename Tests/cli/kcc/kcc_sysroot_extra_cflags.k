// A SYSROOT.toml's extra_cflags reach every C/C++ compile for that root. The
// root here is the bundled x86_64-linux-musl one with one key added:
// extra_cflags = ["-DKAIRO_ROOT_FLAG=7", "-mavx2"].
//
// - kcc: a C input sees the macro and the AVX2 target word (__AVX2__).
// - kcc: a user flag that contradicts one of them wins (-mno-avx2 comes after
//   the root's words, and clang takes the last).
// - kairo: the -D reaches its own cc1 line too (it joins cc_defines), but the
//   other words are for C/C++ inputs only and do not change Kairo's target.

fn kairo_root_flag_probe() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, shell, sysroot-x86_64-linux-musl
// RUN: rm -rf %t && mkdir -p %t/root
// RUN: R="$(dirname "$(dirname %kairo_bin)")/sysroot/x86_64-linux-musl"; \
// RUN:   for e in "$R"/*; do ln -s "$e" %t/root/; done; \
// RUN:   rm %t/root/SYSROOT.toml && cp "$R/SYSROOT.toml" %t/root/SYSROOT.toml
// RUN: printf 'extra_cflags  = ["-DKAIRO_ROOT_FLAG=7", "-mavx2"]\n' >> %t/root/SYSROOT.toml
// RUN: printf 'int kairo_c_input(void) { return 0; }\n' > %t/t.c
//
// RUN: %kcc --target=x86_64-linux-musl --sysroot=%t/root -Xkairo --sysroot-exact -E -dM %t/t.c \
// RUN:   | %FileCheck %s --check-prefix=KCC
// KCC-DAG: #define KAIRO_ROOT_FLAG 7
// KCC-DAG: #define __AVX2__ 1
//
// RUN: %kcc --target=x86_64-linux-musl --sysroot=%t/root -Xkairo --sysroot-exact -mno-avx2 -E -dM %t/t.c \
// RUN:   | %FileCheck %s --check-prefix=USER
// USER: #define KAIRO_ROOT_FLAG 7
// USER-NOT: #define __AVX2__
//
// RUN: %kairo --target=x86_64-linux-musl --sysroot=%t/root --sysroot-exact --print-clang-args %s \
// RUN:   | %FileCheck %s --check-prefix=CC1
// CC1-NOT: +avx2
// CC1: -DKAIRO_ROOT_FLAG=7
// CC1-NOT: +avx2
