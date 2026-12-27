// A CMOS access is two port accesses, the register's number and its value.
// Two threads on two cores read different registers over and over: neither
// gets the register the other one selected

import os::legacy::cmos
import sys::osthread

ffi "c" fn os_rt_say(msg: unsafe *const u8, len: usize)

static waiting: u32 = 0
static wrong:   u32 = 0

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    unsafe os_rt_say(line.data() as unsafe *const u8, line.size())
}

fn reader(arg: unsafe *void) {
    const reg  = unsafe (arg as usize) as u8
    const want = if reg == cmos::REG_CENTURY => 0x20 as u8 else => cmos::STATUS_D_VALID
    __builtin_atomic_fetch_add(&waiting, 1, MemoryOrder::AcqRel)
    while __builtin_atomic_load(&waiting, MemoryOrder::Acquire) != 2 {
        osthread::yield_now()
    }

    for var i: u32 = 0; i < 200000; ++i {
        if cmos::read(reg) != want {
            __builtin_atomic_fetch_add(&wrong, 1, MemoryOrder::Relaxed)
        }
    }
}

fn main() -> i32 {
    try {
        var a = unsafe osthread::create(
            reader,
            unsafe (cmos::REG_CENTURY as usize as unsafe *void),
            osthread::Options {},
        )

        var b = unsafe osthread::create(
            reader,
            unsafe (cmos::REG_STATUS_D as usize as unsafe *void),
            osthread::Options {},
        )

        osthread::join(a)
        osthread::join(b)
        say(f"wrong readings: {wrong}")
    } catch {
        say("no threads")
    }

    say("cmos done")
    return 0
}

// CHECK:      wrong readings: 0
// CHECK-NEXT: cmos done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.elf --smp 2 --until "cmos done" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.x64 --x86_64 --smp 2 --until "cmos done" | %FileCheck %s
