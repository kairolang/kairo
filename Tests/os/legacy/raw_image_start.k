// A raw image (--image=boot-sector, --image=flat) holds what the image
// script lays out from the base on, never the ELF and program headers of the
// link, at any base: a boot sector is 512 bytes, its start code first and
// 0xAA55 last, and a flat image whose base is not 4 KiB aligned opens with
// its jump (e9).

fn main() -> i32 {
    return 0
}

// SIZE: {{^ *}}512{{$}}
// SIG: 55 aa
// BOOT: fa
// FLAT: e9

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.img %t.flat32 %t.flat64
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding --image=boot-sector -o %t.img
// RUN: wc -c < %t.img | %FileCheck %s --check-prefix=SIZE
// RUN: od -An -tx1 -j510 -N2 %t.img | %FileCheck %s --check-prefix=SIG
// RUN: od -An -tx1 -N1 %t.img | %FileCheck %s --check-prefix=BOOT
// RUN: %kairo %s --target=i686-unknown-none-elf --freestanding --image=flat --image-base 0x100200 -o %t.flat32
// RUN: od -An -tx1 -N1 %t.flat32 | %FileCheck %s --check-prefix=FLAT
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --image=flat --image-base 0x200200 -o %t.flat64
// RUN: od -An -tx1 -N1 %t.flat64 | %FileCheck %s --check-prefix=FLAT
