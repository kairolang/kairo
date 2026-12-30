// Threads at work on one FAT volume of a legacy BIOS machine: three threads
// each create, write, rename and remove files in one directory at the same
// time (the scheduler preempts them in the middle of the driver's calls),
// then the main thread reads every survivor back. The run test then checks
// the volume on the host: every file present, the FAT consistent.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::osthread
import sys::tty

eval WORKERS: usize = 3
eval FILES:   i32   = 16

// 0 kept, 1 renamed, 2 removed, 3 a call failed; one slot a file
static fate:  [u8; 64]
static ended: u32 = 0

fn say(text: string) {
    var line = text.copy()
    line.push_string("\n")
    try {
        tty::write_text(handle::stdout(), OsStr::of(line).bytes())
    } catch { }
}

// the byte `pos` of file `i` of thread `k`, and the file's length
fn byte_at(k: usize, i: i32, pos: usize) -> u8 {
    return (k * 37 + (i as usize) * 5 + pos) as u8
}

fn length_of(i: i32) -> usize {
    return 300 + (i as usize) * 211
}

fn make(k: usize, i: i32) panic(FsError!) {
    var h = fs::open(
        OsStr::of(f"/par/thread number {k} file {i}.dat"),
        fs::OpenOptions { write: true, create: true },
    )

    var chunk: [u8; 512]
    var done:  usize = 0
    const n = length_of(i)
    while done < n {
        var m = n - done
        if m > 512 {
            m = 512
        }

        for var j: usize = 0; j < m; ++j {
            chunk[j] = byte_at(k, i, done + j)
        }

        var view: [const u8;] = chunk[0..m]
        done += handle::write(h.raw(), view)
    }

    handle::close(h)
}

fn worker(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var i: i32 = 0; i < FILES; ++i {
        const slot = k * (FILES as usize) + (i as usize)
        try {
            make(k, i)
            if i % 3 == 1 {
                fs::rename(
                    OsStr::of(f"/par/thread number {k} file {i}.dat"),
                    OsStr::of(f"/par/r{k}_{i}.dat"),
                    false,
                )
                fate[slot] = 1
            } else if i % 3 == 2 {
                fs::remove_file(OsStr::of(f"/par/thread number {k} file {i}.dat"))
                fate[slot] = 2
            }
        } catch {
            fate[slot] = 3
        }
    }

    __builtin_atomic_fetch_add(&ended, 1, MemoryOrder::Release)
}

// the file's contents are the pattern of (k, i)
fn holds(const path: string, k: usize, i: i32) panic(FsError!) -> bool {
    var h = fs::open(OsStr::of(path), fs::OpenOptions { read: true })
    var chunk: [u8; 512]
    var at: usize = 0
    loop {
        var view: [u8;] = chunk[0..512]
        const got = handle::read(h.raw(), &view)
        if got == 0 {
            break
        }

        for var j: usize = 0; j < got; ++j {
            if chunk[j] != byte_at(k, i, at + j) {
                return false
            }
        }

        at += got
    }

    return at == length_of(i)
}

fn run() panic(FsError!, SpawnError!) {
    say("fs threads:")
    fs::create_dir(OsStr::of("/par"), 0o777)
    var a = unsafe osthread::create(worker, unsafe (1 as usize as unsafe *void), osthread::Options {})
    var b = unsafe osthread::create(worker, unsafe (2 as usize as unsafe *void), osthread::Options {})
    var c = unsafe osthread::create(worker, unsafe (3 as usize as unsafe *void), osthread::Options {})
    osthread::join(a)
    osthread::join(b)
    osthread::join(c)

    var failed = 0
    var good   = 0
    var bad    = 0
    for var k: usize = 1; k <= WORKERS; ++k {
        for var i: i32 = 0; i < FILES; ++i {
            const f = fate[k * (FILES as usize) + (i as usize)]
            if f == 3 {
                failed += 1
            } else if f == 2 {
                if fs::exists(OsStr::of(f"/par/thread number {k} file {i}.dat")) {
                    bad += 1
                }
            } else {
                const p = if f == 1 => f"/par/r{k}_{i}.dat" else => f"/par/thread number {k} file {i}.dat"
                try {
                    if holds(p, k, i) {
                        good += 1
                    } else {
                        bad += 1
                    }
                } catch {
                    bad += 1
                }
            }
        }
    }

    say(f"fs threads: {failed} calls failed, {good} files read back, {bad} wrong")
}

fn main() -> i32 {
    try {
        run()
    } catch {
        say("fs threads: failed")
    }

    say("fs threads done")
    return 0
}
