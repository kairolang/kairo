// A 16-bit program with the library and no --image is an ELF with the layout
// of --image=flat: loaded at 0x7E00, the statics below 64 KiB, the code in a
// segment of its own, and entered at the start code that sets the segments
// and the stack before main. It links at every -O level: what the program
// does not use is left out, and -fno-gc-sections keeps it. What only the
// hardware names stays when it is marked: retain in C, --undefined for any
// function. A link that names a layout of its own keeps that layout, and so
// does a link that compiles no Kairo source

ffi "C" fn lone_handler() { }

fn main() -> i32 {
    return 0
}

// SAME: entry 0x7e00, the image's bytes: True
// FLAT: --gc-sections
// FLAT: --nmagic
// FLAT-NOT: -e os_legacy_start
// OWN-NOT: --gc-sections
// OWN-NOT: --nmagic
// OWN: -e {{main|lone_handler}}
// SCRIPT-NOT: --nmagic
// SCRIPT: -e os_legacy_start
// KEPT-DAG: table_kept
// KEPT-DAG: lone_handler
// ALL: error [L002E]: 16-bit code holds at most 64 KiB of code: one real-mode segment

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -f %t.elf %t.img %t.o0.elf %t.o0.img %t.free.elf %t.free.img %t.dbg %t.all %t.keep %t.map
// RUN: %kairo %s --target=i686-unknown-none-code16 -Oz -o %t.elf
// RUN: %kairo %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.img
// RUN: python3 %S/inputs/elf16_is_flat.py %t.elf %t.img | %FileCheck %s --check-prefix=SAME
// RUN: %kairo %s --target=i686-unknown-none-code16 --print-ld-args -o %t.args | %FileCheck %s --check-prefix=FLAT
// RUN: %kairo %s --target=i686-unknown-none-code16 -o %t.o0.elf
// RUN: %kairo %s --target=i686-unknown-none-code16 --image=flat -o %t.o0.img
// RUN: python3 %S/inputs/elf16_is_flat.py %t.o0.elf %t.o0.img | %FileCheck %s --check-prefix=SAME
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding -Oz -o %t.free.elf
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding -Oz --image=flat -o %t.free.img
// RUN: python3 %S/inputs/elf16_is_flat.py %t.free.elf %t.free.img | %FileCheck %s --check-prefix=SAME
// RUN: %kairo %s --target=i686-unknown-none-code16 -g -o %t.dbg
// RUN: grep -q debug_info %t.dbg
// RUN: { %kairo %s --target=i686-unknown-none-code16 -fno-gc-sections -o %t.all 2>&1 || true; } | %FileCheck %s --check-prefix=ALL
// RUN: test ! -e %t.all
// RUN: %kairo %s %S/inputs/elf16_keep.c --target=i686-unknown-none-code16 --linker-arg=--undefined=lone_handler --map-file=%t.map -o %t.keep
// RUN: %FileCheck %s --check-prefix=KEPT --implicit-check-not=table_dropped < %t.map

// A layout of the program's own, and links that compile no Kairo source: an
// object, and an object with the library, with an entry of its own and with
// the start code of the image
// RUN: rm -f %t.o %t.a %t.b %t.c %t.d %t.e
// RUN: %kairo %s --target=i686-unknown-none-code16 -Oz --linker-arg=%S/inputs/elf16_own.ld --print-ld-args -o %t.a | %FileCheck %s --check-prefix=SCRIPT
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -c -o %t.o
// RUN: %kairo %t.o --target=i686-unknown-none-code16 --print-ld-args -o %t.b | %FileCheck %s --check-prefix=OWN
// RUN: %kairo %t.o --target=i686-unknown-none-code16 --linker-script=%S/inputs/elf16_own.ld --print-ld-args -o %t.c | %FileCheck %s --check-prefix=OWN
// RUN: %kairo %t.o --target=i686-unknown-none-code16 --kairo-lib --entry=lone_handler --print-ld-args -o %t.d | %FileCheck %s --check-prefix=OWN
// RUN: %kairo %t.o --target=i686-unknown-none-code16 --kairo-lib --freestanding -o %t.e

// An object of -c is not split into sections: a linker script of the
// program's own can name `.text` alone
// RUN: %kairo %s --target=i686-unknown-none-code16 -c --print-clang-args -o %t.f | %FileCheck %s --check-prefix=WHOLE
// WHOLE-NOT: -ffunction-sections
