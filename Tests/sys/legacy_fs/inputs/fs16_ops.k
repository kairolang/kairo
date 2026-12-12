// sys::fs in 16-bit code: the FAT driver over int 13h, in an image past
// 64 KiB whose heap lies above 64 KiB (fs16_run.k). Each step prints what
// it found.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn ok(step: [const u8;], good: bool) {
    say(step)
    say(if good => b" ok\n" else => b" FAILED\n")
}

fn put(path: [const u8;], data: [const u8;]) panic(FsError!) {
    var h = fs::open(
        OsStr::from_bytes(path),
        fs::OpenOptions { write: true, create: true, truncate: true },
    )

    var done: usize = 0
    while done < data.size() {
        done += handle::write(h.raw(), data[done..data.size()])
    }

    handle::close(h)
}

// the file's bytes into `out`, which has room for all of them
fn get(path: [const u8;], @inout out: [u8;]) panic(FsError!) -> usize {
    var h = fs::open(OsStr::from_bytes(path), fs::OpenOptions { read: true })
    var n: usize = 0
    loop {
        var   rest: [u8;] = out[n..out.size()]
        const got         = handle::read(h.raw(), &rest)
        if got == 0 {
            break
        }

        n += got
    }

    handle::close(h)
    return n
}

fn holds(path: [const u8;], want: [const u8;]) panic(FsError!) -> bool {
    var   buf:  [u8; 64]
    var   view: [u8;]    = buf[0..64]
    const n              = get(path, &view)
    if n != want.size() {
        return false
    }

    for var i: usize = 0; i < n; ++i {
        if buf[i] != want[i] {
            return false
        }
    }

    return true
}

fn steps() panic(FsError!) {
    put(b"/hello.txt", b"hello from 16-bit code")
    ok(b"write and read", holds(b"/hello.txt", b"hello from 16-bit code"))

    // 20000 bytes from the heap and back into it: whole sectors move
    // between the disk and a buffer above 64 KiB
    var big: [u8]
    for var i: usize = 0; i < 20000; ++i {
        big.push((i % 251) as u8)
    }

    var whole: [const u8;] = big[0..20000]
    put(b"/big.bin", whole)
    var back: [u8]
    back.resize(20000, 0)
    var   into: [u8;] = back[0..20000]
    const n           = get(b"/big.bin", &into)
    var   same        = n == 20000
    for var i: usize = 0; same && i < 20000; ++i {
        same = back[i] == (i % 251) as u8
    }

    ok(b"big file", same)

    fs::create_dir(OsStr::of("/dir"), 0o755)
    put(b"/dir/a long file name.txt", b"long")
    fs::rename(
        OsStr::of("/dir/a long file name.txt"),
        OsStr::of("/moved.txt"),
        false,
    )

    ok(b"rename", holds(b"/moved.txt", b"long"))
    put(b"/gone.txt", b"bye")
    fs::remove_file(OsStr::of("/gone.txt"))
    ok(b"remove", !fs::exists(OsStr::of("/gone.txt")))
    var root = fs::DirReader::open(OsStr::of("/"))
    for e in root {
        say(e.name.bytes())
        say(if e.file_type == fs::FileType::Dir => b"/\n" else => b"\n")
    }
}

fn main() -> i32 {
    say(b"legacy16 fs:\n")
    try {
        steps()
    } catch e: IoError {
        say(b"IoError\n")
    } catch {
        say(b"error\n")
    }

    say(b"legacy16 fs done\n")
    return 0
}
