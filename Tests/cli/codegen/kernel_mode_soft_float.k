// --kernel-mode on x86-64 is soft float: clang's -msoft-float on Kairo files and
// on C inputs alike, and __KAIRO_SOFT_FLOAT__ defined for both. i686, another
// architecture and a normal build have neither.

eval if defined!(__KAIRO_SOFT_FLOAT__) {
    compile_error!("soft")
} else {
    compile_error!("hard")
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-clang-args --target=x86_64-unknown-none-elf --kernel-mode 2>&1 || true; } | %FileCheck %s --check-prefix=WORDS
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-musl --kernel-mode 2>&1 || true; } | %FileCheck %s --check-prefix=WORDS
// WORDS: -no-implicit-float -target-feature -sse -msoft-float -D__KAIRO_SOFT_FLOAT__
// RUN: { %kairo %s --print-clang-args --target=i686-unknown-none-elf --kernel-mode 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// RUN: { %kairo %s --print-clang-args --target=aarch64-unknown-none-elf --kernel-mode 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// RUN: { %kairo %s --print-clang-args --target=x86_64-unknown-none-elf 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE-NOT: -msoft-float
// NONE-NOT: SOFT_FLOAT
// RUN: not %kairo %s --type-check-only --no-builtins --no-oslib --no-syslib --no-stdlib --target=x86_64-unknown-none-elf --kernel-mode 2>&1 | %FileCheck %s --check-prefix=SOFT
// SOFT: error [{{.*}}]: {{.*}}soft
// RUN: not %kairo %s --type-check-only --no-builtins --no-oslib --no-syslib --no-stdlib --target=i686-unknown-none-elf --kernel-mode 2>&1 | %FileCheck %s --check-prefix=HARD
// RUN: not %kairo %s --type-check-only --no-builtins --no-oslib --no-syslib --no-stdlib --target=x86_64-unknown-none-elf 2>&1 | %FileCheck %s --check-prefix=HARD
// HARD: error [{{.*}}]: {{.*}}hard
// a C input: the same convention, the macro, and no long double
// RUN: %kairo %S/inputs/soft_float.c -c --target=x86_64-unknown-none-elf --kernel-mode --cxx-define=WANT_SOFT -S -o %t.s
// RUN: %FileCheck %s --check-prefix=CASM --input-file=%t.s
// CASM-LABEL: scale:
// CASM-NOT: {{xmm|fld|fst}}
// CASM: callq{{.*}}__muldf3
// RUN: %kairo %S/inputs/soft_float.c -c --target=i686-unknown-none-elf --kernel-mode -o %t.o
// RUN: not %kairo %S/inputs/soft_float.c -c --target=x86_64-unknown-none-elf --kernel-mode --cxx-define=WANT_SOFT --cxx-define=LONG -o %t.o 2>&1 | %FileCheck %s --check-prefix=CLONG
// CLONG: error{{.*}}'long double' type support
