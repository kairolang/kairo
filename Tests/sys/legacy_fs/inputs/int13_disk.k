// sys's block layer in 16-bit code: the root volume found through int 13h,
// its boot sector read, and a sector of the volume's last cluster (free on
// a fresh volume) written and read back.

import sys::handle
import sys::standin::disk
import sys::tty

static buf: [u8; 512]
static back: [u8; 512]

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch {
    }
}

fn main() -> i32 {
    say(b"legacy16 disk:\n")
    const found? = disk::find_root(unsafe &buf[0])
    if found == null {
        say(b"no volume\n")
        say(b"legacy16 done\n")
        return 1
    }

    var v = found ?? disk::Volume()
    say(if v.disk.unit >= 0x80 => b"hard disk\n" else => b"floppy\n")
    say(if v.disk.ext => b"extended calls\n" else => b"chs calls\n")
    try {
        disk::disk_read(&v.disk, v.base, 1, unsafe &buf[0])
        say(if disk::is_fat_boot(unsafe &buf[0]) => b"boot sector ok\n" else => b"boot sector wrong\n")
        const total = if disk::ld16(unsafe &buf[0], 19) != 0 => disk::ld16(unsafe &buf[0], 19) else => disk::ld32(unsafe &buf[0], 32)
        const last  = v.base + (total - 1) as u64
        for var i: usize = 0; i < 512; ++i {
            buf[i] = (i * 7 + 3) as u8
        }

        disk::disk_write(&v.disk, last, 1, unsafe &buf[0])
        disk::disk_read(&v.disk, last, 1, unsafe &back[0])
        var same = true
        for var i: usize = 0; i < 512; ++i {
            same = same && back[i] == buf[i]
        }

        say(if same => b"write and read back ok\n" else => b"read back differs\n")
    } catch {
        say(b"disk error\n")
    }

    say(b"legacy16 done\n")
    return 0
}
