// --image=multiboot2 with 64-bit code: an ELF at 1 MiB whose first loaded
// bytes are the Multiboot2 header, then a Multiboot header whose flags ask
// for the memory map and give the load addresses (bit 16), which QEMU's
// -kernel reads in place of a 64-bit ELF's program headers. The entry is
// 32-bit code that maps the low 4 GiB and enters long mode, then calls the
// program's entry with the loader's magic and information address: a
// --freestanding kmain checks the magic, and threads run on four cores of a
// program with the os layer's start code.
// (inputs/threads_smp_program.k)

// HEADER: d6 50 52 e8 00 00 00 00 18 00 00 00 12 af ad 17
// HEADER-NEXT: 00 00 00 00 08 00 00 00 02 b0 ad 1b 02 00 01 00
// ELF: 7f 45 4c 46 02
// KMAIN: kmain: Multiboot magic
// SPREAD: smp spread: cores 4, work 3200000

eval if defined!(KMAIN) {
    ffi "c" {
        fn mb64_report(magic: u32)
    }
}

@export("kmain")
pub fn kmain(magic: u32, info: usize) -> i32 {
    eval if defined!(KMAIN) {
        unsafe mb64_report(magic)
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.elf %t.k.elf %t.smp
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 --entry kmain -o %t.elf
// RUN: %if grub-file %{ grub-file --is-x86-multiboot2 %t.elf %}
// RUN: %if grub-file %{ grub-file --is-x86-multiboot %t.elf %}
// RUN: od -An -tx1 -N5 %t.elf | %FileCheck %s --check-prefix=ELF
// RUN: od -An -tx1 -j4096 -N32 %t.elf | %FileCheck %s --check-prefix=HEADER
// RUN: %kairo %s %S/inputs/mb64_say.c -DKMAIN --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 --entry kmain -o %t.k.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.k.elf --x86_64 --until "magic" | %FileCheck %s --check-prefix=KMAIN
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_smp_program.k %S/inputs/threads_smp.c -DSPREAD --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.smp
// RUN: python3 %S/inputs/qemu_kernel.py %t.smp --x86_64 --smp 4 --until "smp: done" | %FileCheck %s --check-prefix=SPREAD
