// The VGA text console under threads, on a legacy BIOS machine in protected
// mode: three threads each write 150 lines through sys::handle, one call a
// line, then the program reads the text buffer back. The console is one
// device with a cursor and a CRTC index and data port pair: a write that
// another thread's write cuts into leaves a row of mixed lines or a line with
// a character missing, so every row of the screen must be one whole line.

import os::arch::x86 as arch_x86
import sys::handle
import sys::osthread
import sys::tty

static ended: u32 = 0

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn writer(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var i: u32 = 0; i < 150; ++i {
        var line: [u8; 56]
        line[0] = 0x54
        line[1] = 0x30 + k as u8
        line[2] = 0x20
        line[3] = 0x30 + (i / 100) as u8
        line[4] = 0x30 + ((i / 10) % 10) as u8
        line[5] = 0x30 + (i % 10) as u8
        line[6] = 0x20
        for var j: usize = 7; j < 55; ++j {
            line[j] = 0x2E
        }

        line[55] = 0x0A
        try {
            tty::write_text(handle::stdout(), line[0..56])
        } catch { }
    }

    __builtin_atomic_fetch_add(&ended, 1, MemoryOrder::Release)
}

// a row is blank or "Tk iii " and 48 dots
fn row_whole(row: u32) -> bool {
    var chars: [u8; 80]
    for var c: u32 = 0; c < 80; ++c {
        chars[c as usize] = (arch_x86::mmio_read16((0xB8000 + 2 * (row * 80 + c) as usize) as u64) & 0xFF) as u8
    }

    var blank = true
    for var c: usize = 0; c < 80; ++c {
        blank = blank && chars[c] == 0x20
    }

    if blank {
        return true
    }

    if chars[0] != 0x54 || chars[1] < 0x31 || chars[1] > 0x33 || chars[2] != 0x20 || chars[6] != 0x20 {
        return false
    }

    for var c: usize = 3; c < 6; ++c {
        if chars[c] < 0x30 || chars[c] > 0x39 {
            return false
        }
    }

    for var c: usize = 7; c < 55; ++c {
        if chars[c] != 0x2E {
            return false
        }
    }

    for var c: usize = 55; c < 80; ++c {
        if chars[c] != 0x20 {
            return false
        }
    }

    return true
}

fn main() -> i32 {
    try {
        var a = unsafe osthread::create(writer, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(writer, unsafe (2 as usize as unsafe *void), osthread::Options {})
        var c = unsafe osthread::create(writer, unsafe (3 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        osthread::join(c)
    } catch {
        say(b"threads failed\n")
    }

    var bad: u32 = 0
    for var r: u32 = 0; r < 25; ++r {
        if !row_whole(r) {
            ++bad
        }
    }

    say(if bad == 0 => b"tty threads: every row a whole line\n" else => b"tty threads: rows broken\n")
    say(b"tty threads done\n")
    return 0
}
