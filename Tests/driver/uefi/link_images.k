// Each UEFI target links a program that uses the builtin library to an EFI
// application of that arch: a PE image (PE32 on the 32-bit arches) with
// subsystem 10. RISC-V and LoongArch images are linked as ELF and rewritten.
// With no -o the image is a.efi.

ffi "c" fn efi_main(image: unsafe *void, system_table: unsafe *void) -> usize {
    var v: [i32]
    for var i: i32 = 0; i < 10; ++i {
        v.push(i)
    }
    var s = f"{v.size()} items"
    return if (s.size() == 7) => (0) else => 1
}

// X8664: machine=0x8664 format=PE32+ subsystem=10
// I686: machine=0x014c format=PE32 subsystem=10
// AARCH64: machine=0xaa64 format=PE32+ subsystem=10
// ARMV7: machine=0x01c2 format=PE32 subsystem=10
// RISCV64: machine=0x5064 format=PE32+ subsystem=10
// LOONGARCH64: machine=0x6264 format=PE32+ subsystem=10

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, sysroot-i686-uefi, sysroot-aarch64-uefi, sysroot-armv7-uefi, sysroot-riscv64-uefi, sysroot-loongarch64-uefi
// RUN: rm -f %t-x86_64.efi
// RUN: %kairo %s --target=x86_64-unknown-uefi -o %t-x86_64.efi
// RUN: %pe_header %t-x86_64.efi | %FileCheck %s --check-prefix=X8664
// RUN: rm -f %t-i686.efi
// RUN: %kairo %s --target=i686-unknown-uefi -o %t-i686.efi
// RUN: %pe_header %t-i686.efi | %FileCheck %s --check-prefix=I686
// RUN: rm -f %t-aarch64.efi
// RUN: %kairo %s --target=aarch64-unknown-uefi -o %t-aarch64.efi
// RUN: %pe_header %t-aarch64.efi | %FileCheck %s --check-prefix=AARCH64
// RUN: rm -f %t-armv7.efi
// RUN: %kairo %s --target=armv7-unknown-uefi -o %t-armv7.efi
// RUN: %pe_header %t-armv7.efi | %FileCheck %s --check-prefix=ARMV7
// RUN: rm -f %t-riscv64.efi
// RUN: %kairo %s --target=riscv64-unknown-uefi -o %t-riscv64.efi
// RUN: %pe_header %t-riscv64.efi | %FileCheck %s --check-prefix=RISCV64
// RUN: rm -f %t-loongarch64.efi
// RUN: %kairo %s --target=loongarch64-unknown-uefi -o %t-loongarch64.efi
// RUN: %pe_header %t-loongarch64.efi | %FileCheck %s --check-prefix=LOONGARCH64
// RUN: rm -rf %t.d && mkdir %t.d && cd %t.d && %kairo %s --target=x86_64-unknown-uefi
// RUN: %pe_header %t.d/a.efi | %FileCheck %s --check-prefix=X8664
