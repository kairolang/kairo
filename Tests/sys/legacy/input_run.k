// Keyboard input on a legacy BIOS: a cooked read echoes the keys, lets
// Backspace take one back and ends at Enter with "\n"; a raw read gives the
// keys as typed, Enter as "\r" and the cursor keys as escape sequences.
// In 16-bit code the keys come through int 16h, typed on the serial port,
// which SeaBIOS reads as the keyboard. In protected mode they come from
// COM1 and from the PS/2 controller, whose keys QEMU's monitor presses
// (sendkey). In 64-bit code, which no loader here starts, the program builds.

import sys::handle
import sys::tty

fn put(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch {
    }
}

// each byte of `b` in hexadecimal, space-separated
fn put_hex(b: [const u8;]) {
    const digits = b"0123456789abcdef"
    var cell: [u8; 3] = [0, 0, 0x20]
    for c in b {
        cell[0] = digits[(c >> 4) as usize]
        cell[1] = digits[(c & 15) as usize]
        put(cell[0..3])
    }
}

fn main() -> i32 {
    var buf: [u8; 32]
    var view: [u8;] = buf[0..32]
    try {
        put(b"cooked> ")
        const n = handle::read(handle::stdin(), &view)
        put(b"[")
        put_hex(view[0..n])
        put(b"]\n")

        var m = tty::enter_raw(handle::stdin())
        put(b"raw> ")
        var got: usize = 0
        while got < 5 {
            var rest: [u8;] = buf[got..32]
            got += handle::read(handle::stdin(), &rest)
        }
        tty::restore(handle::stdin(), m)
        put(b"[")
        put_hex(buf[0..got])
        put(b"]\n")
    } catch {
        put(b"failed\n")
    }
    put(b"input done\n")
    return 0
}

// The cooked line: "a", "b" taken back, "c", Enter. The echo shows the
// keys and Backspace's BS, space, BS.
// CHECK: cooked> ab
// CHECK: [61 63 0a ]
// Raw: "x", Enter, then the up arrow as ESC [ A.
// CHECK-NEXT: raw> [78 0d 1b 5b 41 ]
// CHECK-NEXT: input done
// The PS/2 run: "a", "b" taken back, Shift-C, Enter; then "x", Enter, Up.
// PS2: [61 43 0a ]
// PS2: [78 0d 1b 5b 41 ]
// PS2: input done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --send "cooked> " 'ab\x7fc\r' --send "raw> " 'x\r\x1b[A' --until "input done" | %FileCheck %s
// RUN: rm -f %t.elf %t.x64
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --send "cooked> " 'ab\x7fc\r' --send "raw> " 'x\r\x1b[A' --until "input done" | %FileCheck %s
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --send "cooked> " '\x01csendkey a\nsendkey b\nsendkey backspace\nsendkey shift-c\nsendkey ret\n\x01c' --send "raw> " '\x01csendkey x\nsendkey ret\nsendkey up\n\x01c' --until "input done" | %FileCheck %s --check-prefix=PS2
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-none-elf --image=flat -o %t.x64
