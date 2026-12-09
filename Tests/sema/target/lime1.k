// RUN: %if sysroot-wasm32-wasi %{ { %kairo %s --type-check-only --target wasm32-wasi --mcpu=mvp 2>&1 || true; } | %FileCheck %s --check-prefix=MVP --implicit-check-not=error %}
// RUN: %if sysroot-wasm32-wasi %{ { %kairo %s --type-check-only --target wasm32-wasi --mcpu=lime1 2>&1 || true; } | %FileCheck %s --check-prefix=LIME --allow-empty --implicit-check-not=error %}
//
// On wasm32 an `arch=` level above the build's is refused; the
// build's own level is accepted.

// LIME-NOT: error
// MVP: lime1.k:[[@LINE+1]]:9: error [SC001E]: '@target("arch=lime1")' needs {{.*}} in the build's level on wasm32
@target("arch=lime1")
fn lime() { }

fn main() -> i32 { return 0 }
