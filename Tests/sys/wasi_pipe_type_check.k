// sys::pipe exists on WASI preview 1 and preview 2: the generator gives
// both the stand-in's create, and a program of the pipe and the handle calls
// on it type-checks on each, with no error.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py matrix | %FileCheck --check-prefix=MATRIX %s
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasip2 %S/legacy/inputs/use_pipe.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/legacy/inputs/use_pipe.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// MATRIX: pipe::create {{.*}} hand:create_else hand:create_else hand:create_else hand:create_else hand:create_else{{$}}
// CLEAN-NOT: error
