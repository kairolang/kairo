// The ATA block layer under threads, with no file system above it: three
// threads each write two sectors of the volume's free tail and read them
// back, over and over, while the scheduler preempts them wherever it likes.
// Every command is a sequence of port accesses, so two threads inside the
// controller at once corrupt each other's transfer or hang the poll.

import sys::error::*
import sys::handle
import sys::osthread
import sys::standin::disk
import sys::tty

eval WORKERS: usize = 3
eval ROUNDS:  u32   = 150

static vol:   disk::Volume
static last:  u64 = 0
static bad:   u32 = 0
static ended: u32 = 0
static out:   [u8; 3072]
static back:  [u8; 3072]

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn worker(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    const o = (k - 1) * 1024
    var d = vol.disk
    for var r: u32 = 0; r < ROUNDS; ++r {
        for var i: usize = 0; i < 1024; ++i {
            out[o + i] = (i * 7 + k * 31 + r as usize) as u8
        }

        try {
            disk::disk_write(&d, last - (k as u64) * 4, 2, unsafe &out[o])
            disk::disk_read(&d, last - (k as u64) * 4, 2, unsafe &back[o])
        } catch {
            __builtin_atomic_fetch_add(&bad, 1, MemoryOrder::Relaxed)
            continue
        }

        for var i: usize = 0; i < 1024; ++i {
            if back[o + i] != out[o + i] {
                __builtin_atomic_fetch_add(&bad, 1, MemoryOrder::Relaxed)
                break
            }
        }
    }

    __builtin_atomic_fetch_add(&ended, 1, MemoryOrder::Release)
}

fn main() -> i32 {
    say(b"ata threads:\n")
    var buf: [u8; 512]
    const found? = disk::find_root(unsafe &buf[0])
    if found == null {
        say(b"no volume\n")
        return 1
    }

    vol = found ?? disk::Volume()
    try {
        disk::disk_read(&vol.disk, vol.base, 1, unsafe &buf[0])
        const total = if disk::ld16(unsafe &buf[0], 19) != 0 => disk::ld16(unsafe &buf[0], 19) else => disk::ld32(unsafe &buf[0], 32)
        last = vol.base + (total - 1) as u64
        var a = unsafe osthread::create(worker, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(worker, unsafe (2 as usize as unsafe *void), osthread::Options {})
        var c = unsafe osthread::create(worker, unsafe (3 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        osthread::join(c)
    } catch {
        say(b"setup failed\n")
    }

    say(if __builtin_atomic_load(&bad, MemoryOrder::Acquire) == 0 => b"ata threads: every transfer intact\n" else => b"ata threads: transfers broken\n")
    say(b"ata threads done\n")
    return 0
}
