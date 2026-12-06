// `defined!` of one of the target's predefined macros, in a file with no
// ffi import, is decided by the preprocessor for that target: `__x86_64__`
// is defined on an x86_64 target and not on an aarch64 one. Each branch of
// the chain defines its own ARCH!, and only the taken one exists; every
// branch's other text stays for Sema.

eval if defined!(__x86_64__) {
    macro ARCH! { 86 }
} else if defined!(__aarch64__) {
    macro ARCH! { 64 }
} else {
    macro ARCH! { 0 }
}

eval A: i32 = ARCH!

fn main() -> i32 { return A }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, sysroot-aarch64-linux-musl
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: { %kairo %s --type-check-only --target aarch64-linux-musl 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: %kairo %s --dump-preprocessed --target x86_64-linux-musl | %FileCheck %s --check-prefix=X86
// X86: eval if defined ! ( __x86_64__ ) {
// X86: } else if defined ! ( __aarch64__ ) {
// X86: } else {
// X86: eval A : i32 = 86
// RUN: %kairo %s --dump-preprocessed --target aarch64-linux-musl | %FileCheck %s --check-prefix=ARM
// ARM: eval if defined ! ( __x86_64__ ) {
// ARM: } else if defined ! ( __aarch64__ ) {
// ARM: } else {
// ARM: eval A : i32 = 64
