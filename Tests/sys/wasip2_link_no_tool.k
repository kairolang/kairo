// A wasm32-wasip2 program is a component, which wasm-component-ld builds.
// With none beside the compiler or on PATH the link fails and says where
// it looked; it never falls back to a core module no host can start.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2, !bundled-wasm-component-ld
// RUN: rm -rf %t.none %t.wasm %t.o && mkdir %t.none
// the root first, with the tools a sysroot build runs on PATH: the compile needs no component
// RUN: %kairo --target wasm32-wasip2 -c %s -o %t.o
// RUN: { env -u KAIRO_WASM_COMPONENT_LD PATH=%t.none %kairo --target wasm32-wasip2 %s -o %t.wasm || true; } 2>&1 | %FileCheck %s
// RUN: test ! -e %t.wasm
// a dry run renders the line without the tool
// RUN: env -u KAIRO_WASM_COMPONENT_LD PATH=%t.none %kairo --target wasm32-wasip2 --print-jobs %s -o %t.wasm | %FileCheck --check-prefix=DRY %s
// CHECK: error [{{L[0-9]+}}E]: a WASI preview 2 program is a component, which wasm-component-ld builds, and it is not in $KAIRO_WASM_COMPONENT_LD (unset or not a file), {{.+}}, or PATH ({{.*}}.none)
// DRY: wasm-component-ld --wasm-ld-path {{.*}}--component-type
