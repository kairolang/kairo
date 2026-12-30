// `-l :file` names a library by its whole file name, which the linker looks
// for in the -L directories: it is no path of an input.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: %kairo %s --target=x86_64-linux-musl --print-ld-args -L /x/lib -l :libfoo.a | %FileCheck %s
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --target=x86_64-windows-gnu --print-ld-args -L /x/lib -l :libfoo.a | %FileCheck %s %}
// RUN: %if sysroot-wasm32-wasi %{ %kairo %s --target=wasm32-wasi --print-ld-args -L /x/lib -l :libfoo.a | %FileCheck %s %}
// CHECK: {{ }}-L/x/lib {{.*}} -l:libfoo.a{{ }}
