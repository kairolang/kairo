// An image with no start code (its own --entry, or --freestanding) still
// links a call to int13::boot_drive and boot_partition, and both read 0xFF:
// nothing learned the boot drive. inputs/boot_drive_report.c writes to COM1.

import os::legacy::int13

ffi "c" {
    fn boot_drive_report(drive: u8, part: u8)
}

fn report() {
    unsafe boot_drive_report(int13::boot_drive(), int13::boot_partition())
}

eval if defined!(OWN_ENTRY) {
    ffi "c" fn own_entry(magic: u32, info: u32) -> i32 {
        report()
        return 0
    }
} else {
    fn main() -> i32 {
        report()
        return 0
    }
}

// CHECK: boot drive ff partition ff
// CHECK-NEXT: unknown done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -f %t.entry %t.free
// RUN: %kairo %s %S/inputs/boot_drive_report.c -DOWN_ENTRY --entry own_entry --target=i686-unknown-none-elf --image=multiboot2 -o %t.entry
// RUN: %kairo %s %S/inputs/boot_drive_report.c --freestanding --target=i686-unknown-none-elf --image=multiboot2 -o %t.free
// RUN: python3 %S/inputs/qemu_kernel.py %t.entry --until "unknown done" | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.free --until "unknown done" | %FileCheck %s
