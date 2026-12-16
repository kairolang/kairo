// The float environment of a program with no OS on x86 is IEEE's default at
// main: round to nearest even, subnormals kept, exceptions masked, the x87
// control word 0x037F. The start code sets it (float_env.h), in the BIOS's
// runtime start (legacy_start.cc) and in a --freestanding entry
// (free_start.c), in 32-bit, 64-bit and 16-bit code.
// (inputs/float_env_program.k, inputs/float_env_probe.c)

// CHECK: float env: default

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.i686 %t.free %t.stage %t.x64 %t.s1 %t.c16
// RUN: %kairo %S/inputs/float_env_program.k %S/inputs/float_env_probe.c --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "default" | %FileCheck %s
// RUN: %kairo %S/inputs/float_env_program.k %S/inputs/float_env_probe.c --target=i686-unknown-none-elf --freestanding --image=multiboot2 -o %t.free
// RUN: python3 %S/inputs/qemu_kernel.py %t.free --until "default" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --freestanding --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo %S/inputs/float_env_program.k %S/inputs/float_env_probe.c --target=x86_64-unknown-none-elf --freestanding --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.x64 --x86_64 --until "default" | %FileCheck %s
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %S/inputs/float_env_program.k %S/inputs/float_env_probe.c --target=i686-unknown-none-code16 --freestanding -Oz --image=flat -o %t.c16
// RUN: %qemu_boot %t.disk %t.s1 %t.c16@1 --until "default" | %FileCheck %s
