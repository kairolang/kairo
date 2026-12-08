// On a target with an operating system the builtin library, its runtime and
// os link against libc, libc++, libc++abi and the compiler-rt builtins, and
// the C startup runs their static constructors. A run that links Kairo code
// with --no-default-libs or --no-crt while the library layers are in the
// build gets U032W naming what it has to supply. No warning when the layers
// are all taken out, when nothing is linked (-c, --type-check-only), under
// --freestanding, or on a target with no operating system.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=LIBS --implicit-check-not=U032
// LIBS: warning [U032W]: --no-default-libs leaves libc, libc++, libc++abi and the compiler-rt builtins off the link, and the builtin library, its runtime and os link against them
// LIBS-NEXT: note [U032N]: supply them with -l and -L, or take the library layers out with --no-builtins --no-oslib --no-syslib --no-stdlib
//
// RUN: { %kairo %s -o %t.exe --no-crt 2>&1 || true; } | %FileCheck %s --check-prefix=CRT --implicit-check-not=U032
// CRT: warning [U032W]: --no-crt leaves the C startup objects off the link, and they run the static constructors of the library layers before main
// CRT-NEXT: note [U032N]: supply an entry point (-e) that runs the static constructors, or take the library layers out with --no-builtins --no-oslib --no-syslib --no-stdlib
//
// RUN: { %kairo %s -o %t.exe --no-crt --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH --implicit-check-not=U032
// BOTH: warning [U032W]: --no-default-libs leaves
// BOTH-NEXT: note [U032N]: supply them with -l and -L
// BOTH: warning [U032W]: --no-crt leaves
// BOTH-NEXT: note [U032N]: supply an entry point (-e)
//
// RUN: { %kairo %s -o %t.exe --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: { %kairo %s -c -o %t.o --no-crt --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: { %kairo %s --type-check-only --no-crt --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: { %kairo %s -o %t.exe --freestanding 2>&1 || true; } | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: { %kairo %s -o %t.exe --target=x86_64-unknown-none-elf --no-crt --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=NONE --allow-empty
// NONE-NOT: U032
