// A 16-bit BIOS program with the prelude, built without --freestanding:
// the second stage of a two-stage boot (inputs/stage1_long.k), in real
// mode. Its start code walks the BIOS's E820 map and gives the heap what
// lies between the end of the image and 64 KiB; a vector of 1000 items, an
// f-string and a static string come from it (inputs/bios_program.k, SMALL).
// The text goes out through crash!, which the runtime writes to the serial
// port.

// CHECK: hello from kairo: 1000 items, last 2997; static data is ready

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: %kairo %S/inputs/stage1_long.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %S/inputs/bios_program.k -DSMALL --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --until "data is ready" | %FileCheck %s
