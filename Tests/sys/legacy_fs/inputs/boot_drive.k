// The program of boot_drive_run.k: which drive and volume sys's root is.

import sys::handle
import sys::standin::disk
import sys::tty

static buf: [u8; 512]

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch {
    }
}

fn hex(v: u64) {
    var t: [u8; 16]
    var n: usize = 0
    var x = v
    loop {
        t[n] = b"0123456789abcdef"[(x & 15) as usize]
        ++n
        x >>= 4
        if x == 0 {
            break
        }
    }

    while n > 0 {
        --n
        say([t[n]])
    }
}

fn main() -> i32 {
    say(b"boot drive: ")
    const found? = disk::find_root(unsafe &buf[0])
    if found == null {
        say(b"no volume\n")
    } else {
        const v = found ?? disk::Volume()
        say(b"root on unit ")
        hex(v.disk.unit as u64)
        say(b" at ")
        hex(v.base)
        say(b"\n")
    }

    say(b"boot drive done\n")
    return 0
}
