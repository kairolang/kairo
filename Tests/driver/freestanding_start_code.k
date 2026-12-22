// A --freestanding program enters at the os layer's start code,
// os_free_start (free_start.c), on a machine with no OS, on x86 UEFI and on
// Linux: the code an OS's loader and C runtime would run before main. Its C
// compiles with the os runtime's macros (__UEFI__, __kairo_env_<env>__), and
// with no heap (no __KAIRO_SYSTEM_STATIC_HEAP__: thread_rt.c is not linked).
// On ELF the link names the TLS template's bounds and reserves the main
// thread's block, except on an x86 OS, where the register is the OS's and
// free_start.c is compiled with __kairo_no_thread_register__. An --entry of
// the program's own, --no-oslib and 16-bit code outside --image=flat (a boot
// sector, a plain ELF) keep the program's entry and link no start code. aarch64, riscv64 and loongarch64 UEFI keep
// uefi_start.c's entry.
// On UEFI the start code calls efi_main, which this program does not define:
// its UEFI lines print the link or compile with -c, never link.

fn main() -> i32 {
    return 3
}

// --no-oslib leaves no default crash handler
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// NONE: kairo-tls{{[^ ]*}}.ld{{'?}} {{.*}}-e os_free_start '--defsym=__kairo_tls_start=ADDR(.tdata)' '--defsym=__kairo_tls_data_end=ADDR(.tdata)+SIZEOF(.tdata)' '--defsym=__kairo_tls_end=ADDR(.tbss)+SIZEOF(.tbss)' '--defsym=__kairo_tls_align=MAX(ALIGNOF(.tdata),ALIGNOF(.tbss))'
// NONE-SAME: /kairo/free_start.o

// OWN: -e kmain
// OWN-NOT: kairo-tls
// OWN-NOT: --defsym
// OWN-NOT: free_start

// NOOS: -e main
// NOOS-NOT: free_start

// SECTOR-NOT: free_start

// CC-ELF: -D__kairo_env_elf__=1
// CC-ELF-NOT: __KAIRO_SYSTEM_STATIC_HEAP__
// CC-ELF-NOT: __kairo_no_thread_register__
// CC-ELF-SAME: -main-file-name free_start.c

// CC-C16: -D__kairo_env_code16__=1
// CC-C16-SAME: -main-file-name free_start.c

// UEFI: /entry:os_free_start
// CC-UEFI: -D__UEFI__=1
// CC-UEFI-NOT: __KAIRO_SYSTEM_STATIC_HEAP__
// CC-UEFI-SAME: -main-file-name free_start.c
// UEFI-A64: /entry:os_uefi_start

// LINUX-B: -e os_free_start
// LINUX-B-NOT: kairo-tls
// LINUX-B-NOT: --defsym
// LINUX-B-SAME: /kairo/free_start.o
// CC-B: -D__kairo_env_musl__=1
// CC-B-SAME: -D__kairo_no_thread_register__=1
// CC-B-SAME: -main-file-name free_start.c

// LINUX-A: kairo-tls{{[^ ]*}}.ld{{'?}} {{.*}}-e os_free_start '--defsym=__kairo_tls_start=ADDR(.tdata)'
// LINUX-A-SAME: /kairo/free_start.o
// CC-A-NOT: __kairo_no_thread_register__
// CC-A: -main-file-name free_start.c

// RUN-B: status 3

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.b
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t.x64 | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --entry=kmain --print-ld-args -o %t.x64 | %FileCheck %s --check-prefix=OWN
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-stdlib --no-crt --no-default-libs --no-oslib --no-syslib --print-ld-args -o %t.x64 | %FileCheck %s --check-prefix=NOOS
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --image=boot-sector --print-ld-args -o %t.img | %FileCheck %s --check-prefix=SECTOR --allow-empty
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t.c16elf | %FileCheck %s --check-prefix=SECTOR --allow-empty
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -v -o %t.x64 2>&1 | grep 'main-file-name free_start.c' | %FileCheck %s --check-prefix=CC-ELF
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --image=flat -v -o %t.c16 2>&1 | grep 'main-file-name free_start.c' | %FileCheck %s --check-prefix=CC-C16
// RUN: %if sysroot-x86_64-uefi %{ %kairo %s --target=x86_64-unknown-uefi --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t.efi | %FileCheck %s --check-prefix=UEFI %}
// RUN: %if sysroot-x86_64-uefi %{ %kairo %s --target=x86_64-unknown-uefi --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -v -c -o %t.efi.o 2>&1 | grep 'main-file-name free_start.c' | %FileCheck %s --check-prefix=CC-UEFI %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo %s --target=aarch64-unknown-uefi --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t.efi | %FileCheck %s --check-prefix=UEFI-A64 %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t.b | %FileCheck %s --check-prefix=LINUX-B %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -v -o %t.b 2>&1 | grep 'main-file-name free_start.c' | %FileCheck %s --check-prefix=CC-B %}
// RUN: %if run-x86_64-linux-musl %{ { %t.b; echo "status $?"; } | %FileCheck %s --check-prefix=RUN-B %}
// RUN: %if sysroot-aarch64-linux-musl %{ %kairo %s --target=aarch64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t.a | %FileCheck %s --check-prefix=LINUX-A %}
// RUN: %if sysroot-aarch64-linux-musl %{ { %kairo %s --target=aarch64-linux-musl --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -v -c -o %t.a.o 2>&1 || true; } | grep 'main-file-name free_start.c' | %FileCheck %s --check-prefix=CC-A %}
