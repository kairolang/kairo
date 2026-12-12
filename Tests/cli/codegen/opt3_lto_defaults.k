// -O3 links with thin LTO beside the section split and the section GC it
// already had: the Kairo TUs are compiled with -flto=thin, so their objects
// are bitcode, and lld runs its LTO at the objects' level (--lto-O3). Each
// part keeps its own switch: --lto=off and -fno-gc-sections win over the
// level. A run that does not link (-c) writes native objects, which any
// linker takes, unless --lto asks for bitcode. -O2 links with no LTO, and
// kcc keeps clang's default of none.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --target=x86_64-linux-musl -O3 --print-clang-args | %FileCheck %s --check-prefix=CC1
// CC1: -ffunction-sections
// CC1: -fdata-sections
// CC1: -flto=thin
// CC1: -flto-unit
// CC1: -O3

// RUN: %kairo %s --target=x86_64-linux-musl -O3 --lto=off --print-clang-args | %FileCheck %s --check-prefix=NOLTO
// NOLTO-NOT: -flto
// NOLTO:     -ffunction-sections
// NOLTO-NOT: -flto

// RUN: %kairo %s --target=x86_64-linux-musl -O3 -fno-gc-sections --print-clang-args | %FileCheck %s --check-prefix=NOGC
// NOGC-NOT: -ffunction-sections
// NOGC-NOT: -fdata-sections
// NOGC:     -flto=thin
// NOGC-NOT: -ffunction-sections

// RUN: %kairo %s --target=x86_64-linux-musl -O3 -c --print-clang-args | %FileCheck %s --check-prefix=OBJ
// RUN: %kairo %s --target=x86_64-linux-musl -O2 --print-clang-args | %FileCheck %s --check-prefix=OBJ
// OBJ-NOT: -flto
// RUN: %kairo %s --target=x86_64-linux-musl -O2 -c --lto=thin --print-clang-args | %FileCheck %s --check-prefix=EXPL
// EXPL: -flto=thin

// The link line.
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O3 --print-ld-args | %FileCheck %s --check-prefix=LD %}
// LD:     --lto-O3
// LD-NOT: --branch-to-branch
// LD:     --gc-sections
// LD:     --icf=safe
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O3 --lto=off --print-ld-args | %FileCheck %s --check-prefix=LDOFF %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O2 --print-ld-args | %FileCheck %s --check-prefix=LDOFF %}
// LDOFF-NOT: --lto-O
// LDOFF:     --gc-sections
// LDOFF-NOT: --lto-O
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O3 -fno-gc-sections --print-ld-args | %FileCheck %s --check-prefix=LDNOGC %}
// LDNOGC:     --lto-O3
// LDNOGC-NOT: {{(^| )}}--gc-sections

// kcc is clang: -O3 alone asks for no LTO.
// RUN: %if kcc && sysroot-x86_64-linux-musl %{ %kcc --target=x86_64-linux-musl -O3 -### %s -o %t.out 2>&1 | %FileCheck %s --check-prefix=KCC %}
// KCC:     -cc1
// KCC-NOT: -flto
// KCC-NOT: --lto-O
