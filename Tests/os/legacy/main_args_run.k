// A BIOS program whose main takes argc, argv and envp: with no command
// line the start code passes argument 0 alone and a null envp, on 32-bit and
// 64-bit Multiboot2 images and in 16-bit code. (inputs/main_args_program.k)

// CHECK: argc=1 argv null=false envp null=true, done
// TWO: argc=1 argv null=false, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.i686 %t.two %t.x64 %t.s1 %t.c16
// RUN: %kairo %S/inputs/main_args_program.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "done" | %FileCheck %s
// RUN: %kairo %S/inputs/main_args_program.k -DNOENV --target=i686-unknown-none-elf --image=multiboot2 -o %t.two
// RUN: python3 %S/inputs/qemu_kernel.py %t.two --until "done" | %FileCheck %s --check-prefix=TWO
// RUN: %kairo %S/inputs/main_args_program.k --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.x64 --x86_64 --until "done" | %FileCheck %s
// RUN: %kairo %S/inputs/stage1_long.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %S/inputs/main_args_program.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.c16
// RUN: %qemu_boot %t.disk %t.s1 %t.c16@1 --until "done" | %FileCheck %s
