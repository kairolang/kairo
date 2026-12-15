// A `void` parameter takes no argument slot: `log(effect(), 3)` passes 3 in
// the first argument register at -O0 and -O2, on the targets where an
// empty class would take one (AAPCS64, Windows x64) and on x86_64 SysV.
// Every call goes to the twin without the `void` parameters; `effect()`
// still runs first.

var trace: i32 = 0

fn effect() -> void {
    trace = trace + 1
}

@no_inline
fn log(a: void, x: i32, b: void) -> i32 {
    return x + trace
}

fn caller() -> i32 {
    return log(effect(), 3, ())
}

// --- lit wiring ---
// REQUIRES: clang, sysroot-x86_64-windows-msvc
// RUN: rm -rf %t.d
// RUN: %kairo %s -O0 --emit=asm --target=aarch64-linux-gnu --cache-dir %t.d/a0
// RUN: grep -vE '^[[:space:]]*(\.|//)|^\.L' %t.d/a0/erase_asm.s | %FileCheck %s --check-prefix=A64
// RUN: %kairo %s -O2 --emit=asm --target=aarch64-linux-gnu --cache-dir %t.d/a2
// RUN: grep -vE '^[[:space:]]*(\.|//)|^\.L' %t.d/a2/erase_asm.s | %FileCheck %s --check-prefix=A64
// RUN: %kairo %s -O0 --emit=asm --target=x86_64-windows-msvc --cache-dir %t.d/w0
// RUN: grep -vE '^[[:space:]]*(\.|#)|^\.L' %t.d/w0/erase_asm.s | %FileCheck %s --check-prefix=WIN
// RUN: %kairo %s -O2 --emit=asm --target=x86_64-windows-msvc --cache-dir %t.d/w2
// RUN: grep -vE '^[[:space:]]*(\.|#)|^\.L' %t.d/w2/erase_asm.s | %FileCheck %s --check-prefix=WIN
// RUN: %kairo %s -O0 --emit=asm --target=x86_64-linux-gnu --cache-dir %t.d/x0
// RUN: grep -vE '^[[:space:]]*(\.|#)|^\.L' %t.d/x0/erase_asm.s | %FileCheck %s --check-prefix=X64

// The twin takes the one `i32` (mangled `Ei`, `YAHH`): `caller` puts 3
// in the first argument register and calls it, with nothing in the second.
// `@no_inline` went to the twin, so the call stays at -O2.
// A64:      _ZN9erase_asm6callerEv:
// A64-NOT:  w1
// A64:      {{mov|ldr}} w0,
// A64-NOT:  w1
// A64:      {{bl|b}} {{.*}}__kairo_erased_log_0_2Ei

// WIN:      "?caller@erase_asm@@YAHXZ":
// WIN-NOT:  %edx
// WIN:      $3,
// WIN-NOT:  %edx
// WIN:      %ecx
// WIN-NOT:  %edx
// WIN:      {{callq|jmp}} "?__kairo_erased_log_0_2@erase_asm@@YAHH@Z"

// X64:      _ZN9erase_asm6callerEv:
// X64:      callq {{.*}}effect
// X64:      %edi
// X64:      callq {{.*}}__kairo_erased_log_0_2Ei
