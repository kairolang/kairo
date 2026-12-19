// The os layer of x86, aarch64 and riscv64 with no OS supplies the crash
// family under --freestanding too, so a program there needs no
// @handler(crash): one that can crash is told the default runs (SC392W). A
// target with no os layer (32-bit Arm with no OS, or x86 under --no-oslib)
// still requires one (SC392E, with a stub fix-it).

fn check(n: i32) -> i32 {
    assert n > 0
    return n
}

fn main() -> i32 {
    eval if defined!(CRASHES) {
        return check(1)
    } else {
        return 0
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --target=i686-unknown-none-code16 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s --type-check-only --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --target=i686-unknown-none-elf 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s --type-check-only --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --target=x86_64-unknown-none-elf 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// NONE-NOT: SC392
// RUN: %kairo %s --type-check-only --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --target=i686-unknown-none-code16 -DCRASHES 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %kairo %s --type-check-only --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --target=aarch64-none-elf -DCRASHES 2>&1 | %FileCheck %s --check-prefix=WARN
// WARN: handler_os_layer.k:12:4: warning [SC392W]: the program defines no '@handler(crash)': when it crashes, the target's default handler runs
// WARN: handler_os_layer.k:14:16: note [SC392N]: the program can crash from here: it has an 'assert'
// WARN-NOT: error
// RUN: { %kairo %s --type-check-only --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target=armv7-none-eabi 2>&1 || true; } | %FileCheck %s --check-prefix=NOLAYER
// RUN: { %kairo %s --type-check-only --freestanding --no-builtins --no-stdlib --no-crt --no-default-libs --no-syslib --no-oslib --target=i686-unknown-none-elf 2>&1 || true; } | %FileCheck %s --check-prefix=NOLAYER
// NOLAYER: handler_os_layer.k:12:4: error [SC392E]: a program on this target must define a function marked '@handler(crash)': nothing else ends it when it crashes
// NOLAYER: fix-it:"{{.*}}handler_os_layer.k":{12:1-12:1}:"@handler(crash){{.*}}fn on_crash(msg: *const u8, len: usize, code: i32) -> !
