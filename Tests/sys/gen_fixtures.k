// The generated text of the fixture functions is committed under gen/golden, so a change
// to the generator shows what it does to real output: `gen.py sys fixtures` rewrites the
// files, and this test fails while they differ. The committed text is then type-checked
// for a Linux and a Windows target against the fixture os library: a function's body is
// compiled only for the target it is selected on, so each target is checked on its own.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-windows-gnu
// RUN: python3 %S/../../Scripts/gen.py sys fixtures --check | %FileCheck %s
// RUN: python3 %S/../../Scripts/gen.py sys --sys %S/gen/sys --os %S/gen/os check | %FileCheck --check-prefix=STATIC %s
// RUN: %kairo --type-check-only --os-dir %S/gen/os --target x86_64-linux-musl %S/gen/use.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --os-dir %S/gen/os --target x86_64-windows-gnu %S/gen/use.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// CHECK: sys_gen fixtures: ok
// STATIC: sys_gen check: ok
// CLEAN-NOT: {{error|warning}}
