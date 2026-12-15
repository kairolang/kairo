// sys::tty on a legacy BIOS. In 16-bit code text goes out through int 10h's
// teletype call, which SeaBIOS also copies to the serial port the test
// reads; a boot sector loads the program from the disk. In protected mode,
// where the BIOS cannot be called, it goes to the VGA text buffer and to
// COM1; QEMU's Multiboot loader starts the kernel. In 64-bit code, which
// no loader here starts, the program builds. The window size comes from
// the BIOS data area; the standard handles are terminals and nothing else
// is.

import sys::error::*
import sys::handle
import sys::tty

fn line(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch {
    }
}

fn main() -> i32 {
    line(b"legacy tty: ")
    line(if tty::is_terminal(handle::stdout()) && !tty::is_terminal(handle::RawHandle { value: 9 }) => b"terminals ok\n" else => b"terminals wrong\n")
    const s = tty::size(handle::stdout())
    line(if s != null && s.cols == 80 && s.rows == 25 => b"size 80x25\n" else => b"size wrong\n")
    try {
        const m = tty::enter_raw(handle::stdin())
        tty::restore(handle::stdin(), m)
        tty::enable_vt(handle::stdout())
        line(b"raw mode ok\n")
    } catch {
        line(b"raw mode failed\n")
    }
    line(b"\xC3\xA9 is not in code page 437\n")
    line(b"legacy done\n")
    return 0
}

// CHECK: legacy tty: terminals ok
// CHECK-NEXT: size 80x25
// CHECK-NEXT: raw mode ok
// CHECK-NEXT: {{.+}} is not in code page 437
// CHECK-NEXT: legacy done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --until "legacy done" | %FileCheck %s
// RUN: rm -f %t.elf %t.x64
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --until "legacy done" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-none-elf --image=flat -o %t.x64
