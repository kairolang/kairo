// wasm-ld bounds the panic site section with __start_/__stop_, as an ELF
// linker does, so a C++ host on wasm reads a panic's file, line and column;
// without the bounds it prints `site (null):0:0`. A program whose panicking
// function has no panic site has no section, and still links.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, shell, sysroot-wasm32-wasi, wasmtime
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc --target=wasm32-wasi -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false %S/inputs/panic_view/view_main.cpp -o app.wasm
// RUN: %wasmtime run -W exceptions=y app.wasm | %FileCheck %s
// CHECK:      site {{.*}}view.k:35:17
// CHECK:      ConfigError key 7 type 1 what: missing config key [ConfigError at {{.*}}view.k:35:17]
// CHECK:      void n -2 what: Plain at {{.*}}view.k:42:16
// RUN: printf 'pub struct E {}\npub fn twice(k: i32) panic(E) -> i32 { return k * 2 }\n' > none.k
// RUN: printf '#include "none.k"\nint main() { auto r = none::twice(4); return ::builtin::value(r) == 8 && !::builtin::site(r).file ? 0 : 1; }\n' > none.cpp
// RUN: %kcc --target=wasm32-wasi -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false none.cpp -o none.wasm
// RUN: %wasmtime run -W exceptions=y none.wasm
