// A pipe end of sys::pipe on a legacy BIOS beside the calls that take a
// file, and poll's non-blocking read and write on it: the program of
// Tests/sys/uefi/pipe_fs_run.k, booted in protected mode by QEMU's
// Multiboot loader with no disk.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../uefi/pipe_fs_run.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --until "pipe fs done" | %FileCheck %S/../uefi/pipe_fs_run.k
