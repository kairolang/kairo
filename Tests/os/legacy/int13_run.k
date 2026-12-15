// int 13h reads: the boot sector loads this second stage with a CHS read
// (inputs/stage1.k), and the stage reads the sector at LBA 9, which the test
// fills with text, once by cylinder/head/sector and once through the
// extended call with a disk address packet. The first hard disk has 63
// sectors a track, so LBA 9 is cylinder 0, head 0, sector 10.

import os::legacy::int10
import os::legacy::int13
import os::legacy::int15
import os::legacy::int1a

static buf: [u8; 512]

fn show(tag: u8) {
    unsafe int10::teletype(tag)
    for var i: usize = 0; i < 11; ++i {
        unsafe int10::teletype(buf[i])
    }

    unsafe int10::teletype(0x0D)
    unsafe int10::teletype(0x0A)
}

fn main() -> i32 {
    var d = int13::DRIVE_HARD_DISK_0
    var unsafe *to = unsafe (unsafe &buf[0] as unsafe *void)
    if unsafe int13::read_chs(d, 0, 0, 10, 1, to) == int13::STATUS_OK {
        show('C' as u8)
    }

    buf[0] = '-' as u8
    if unsafe int13::has_extensions(d) {
        var p = unsafe int13::packet(9, 1, to)
        if unsafe int13::read_ext(d, unsafe &p) == int13::STATUS_OK && p.count == 1 {
            show('L' as u8)
        }
    }

    var t = unsafe int1a::ticks()
    while unsafe int1a::ticks() - t < 3 {}
    unsafe int15::apm_power_off()
    return 0
}

// CHECK: Csector-nine
// CHECK: Lsector-nine

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: printf 'sector-nine' > %t.data
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 %t.data@9 | %FileCheck %s
