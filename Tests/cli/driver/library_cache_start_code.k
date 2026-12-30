// A link of objects with --kairo-lib starts at the os layer's start code,
// whether this link builds the Kairo library or reads it from the cache. A
// link with its own --entry has no start code, and its library is not the
// one a later link reads.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=aarch64-unknown-none-elf -c --emit-scope=inputs -o %t.d/main.o
// RUN: %kairo %s --target=aarch64-unknown-none-elf --freestanding -c --emit-scope=inputs -o %t.d/free.o
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kairo --target=aarch64-unknown-none-elf %t.d/main.o --kairo-lib -o %t.d/a.elf
// RUN: cp %t.d/a.elf %t.d/first.elf
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kairo --target=aarch64-unknown-none-elf %t.d/main.o --kairo-lib -o %t.d/a.elf
// RUN: cmp %t.d/first.elf %t.d/a.elf
// RUN: %nm %t.d/a.elf | %FileCheck %s --check-prefix=BARE
// BARE: T os_virt_start
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/fcache %kairo --target=aarch64-unknown-none-elf %t.d/free.o --kairo-lib --freestanding -o %t.d/f.elf
// RUN: cp %t.d/f.elf %t.d/first.elf
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/fcache %kairo --target=aarch64-unknown-none-elf %t.d/free.o --kairo-lib --freestanding -o %t.d/f.elf
// RUN: cmp %t.d/first.elf %t.d/f.elf
// RUN: %nm %t.d/f.elf | %FileCheck %s --check-prefix=FREE
// FREE: T os_free_start
// The library of a link with its own entry, then a link without one.
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/ocache %kairo --target=aarch64-unknown-none-elf %t.d/main.o --kairo-lib --entry=main -o %t.d/own.elf
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/ocache %kairo --target=aarch64-unknown-none-elf %t.d/main.o --kairo-lib -o %t.d/o.elf
// RUN: %nm %t.d/o.elf | %FileCheck %s --check-prefix=BARE
// RUN: %if sysroot-aarch64-uefi %{ %kairo %s --target=aarch64-unknown-uefi -c --emit-scope=inputs -o %t.d/uefi.o %}
// RUN: %if sysroot-aarch64-uefi %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kairo --target=aarch64-unknown-uefi %t.d/uefi.o --kairo-lib -o %t.d/a.efi %}
// RUN: %if sysroot-aarch64-uefi %{ cp %t.d/a.efi %t.d/first.efi %}
// RUN: %if sysroot-aarch64-uefi %{ env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kairo --target=aarch64-unknown-uefi %t.d/uefi.o --kairo-lib -o %t.d/a.efi %}
// RUN: %if sysroot-aarch64-uefi %{ cmp %t.d/first.efi %t.d/a.efi %}
