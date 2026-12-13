// The driver defines __KAIRO_STACK_SIZE__, the stack size in bytes the program
// is built for, in every Kairo file: the target's fixed size (8 MiB on a
// hosted ELF, 1 MiB on wasm32), --stack-size instead, and a -D of it wins.
// A file with no ffi import sees it through `defined!` and the macro's value.

eval if defined!(__KAIRO_STACK_SIZE__) {
    macro STK! { __KAIRO_STACK_SIZE__! }
} else {
    macro STK! { 0 }
}

eval STACK: usize = STK!

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, sysroot-wasm32-wasi
// RUN: %kairo %s --dump-preprocessed --target x86_64-linux-musl | %FileCheck %s --check-prefix=ELF
// ELF: eval STACK : usize = 8388608
// RUN: %kairo %s --dump-preprocessed --target x86_64-linux-musl --stack-size=3M | %FileCheck %s --check-prefix=SET
// SET: eval STACK : usize = 3145728
// RUN: %kairo %s --dump-preprocessed --target wasm32-wasi | %FileCheck %s --check-prefix=WASM
// WASM: eval STACK : usize = 1048576
// RUN: %kairo %s --dump-preprocessed --target x86_64-linux-musl -D__KAIRO_STACK_SIZE__=4096 | %FileCheck %s --check-prefix=USER
// USER: eval STACK : usize = 4096
