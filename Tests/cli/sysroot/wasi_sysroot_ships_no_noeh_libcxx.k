// The wasm32-wasi sysroot ships only the eh/ libc++ variant: wasi links eh/, so
// no include/ or lib/ directory named noeh may be present.
// REQUIRES: sysroot-wasm32-wasi
// RUN: test -d "$(dirname %kairo_bin)/../sysroot/wasm32-wasi"
// RUN: test -z "$(find "$(dirname %kairo_bin)/../sysroot/wasm32-wasi" -name noeh)"

fn main() -> i32 { return 0 }
