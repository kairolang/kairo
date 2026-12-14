// --image=multiboot2 links a 32-bit ELF at 1 MiB whose first loaded bytes
// are a Multiboot2 header (magic, architecture 0, length 24, checksum, end
// tag), where a loader looks for it: 8-aligned, inside the first 32 KiB of
// the file. The start code gives the entry a stack and the loader's two
// values. `main` keeps its C signature, so an entry that takes them has
// another name, exported and given with --entry.

@export("kmain")
pub fn kmain(magic: u32, info: usize) -> i32 {
    if magic != 0x36D76289 {
        return 1
    }

    return 0
}

// HEADER: d6 50 52 e8 00 00 00 00 18 00 00 00 12 af ad 17
// HEADER-NEXT: 00 00 00 00 08 00 00 00
// ELF: 7f 45 4c 46 01
// MODE: error [L002E]: --image=multiboot2 needs 32-bit or 64-bit code

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.elf
// RUN: %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 --entry kmain -o %t.elf
// RUN: %if grub-file %{ grub-file --is-x86-multiboot2 %t.elf %}
// RUN: od -An -tx1 -N5 %t.elf | %FileCheck %s --check-prefix=ELF
// RUN: od -An -tx1 -j4096 -N24 %t.elf | %FileCheck %s --check-prefix=HEADER
// RUN: { %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=multiboot2 -o %t.elf 2>&1 || true; } | %FileCheck %s --check-prefix=MODE
