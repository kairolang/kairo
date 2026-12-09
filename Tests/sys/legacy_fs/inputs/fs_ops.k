// The operations of sys::fs on a FAT volume of a legacy BIOS machine, each
// step printing what it found. The run tests boot it on a disk whose
// partition holds a fresh FAT12, FAT16 or FAT32 volume, then check the
// volume on the host: the driver's writes must be valid FAT.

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

// the file's bytes, up to 64
fn get(path: [const u8;], @inout out: [u8; 64]) panic(FsError!) -> usize {
    var h = fs::open(OsStr::from_bytes(path), fs::OpenOptions { read: true })
    var view: [u8;] = out[0..64]
    var n:    usize = 0
    loop {
        var   rest: [u8;] = view[n..64]
        const got         = handle::read(h.raw(), &rest)
        if got == 0 {
            return n
        }

        n += got
    }
}

fn same(a: [const u8;], b: [const u8;]) -> bool {
    if a.size() != b.size() {
        return false
    }

    for var i: usize = 0; i < a.size(); ++i {
        if a[i] != b[i] {
            return false
        }
    }

    return true
}

fn holds(path: [const u8;], want: [const u8;]) panic(FsError!) -> bool {
    var   buf: [u8; 64]
    const n                = get(path, &buf)
    var   v:   [const u8;] = buf[0..n]
    return same(v, want)
}

fn steps() panic(FsError!) {
    // create, write, read back
    put(b"/hello.txt", b"hello, fat")
    ok(b"write and read", holds(b"/hello.txt", b"hello, fat"))
    const m = fs::metadata(OsStr::of("/hello.txt"), true)
    ok(
        b"metadata",
        m.size == 10 && m.file_type == fs::FileType::File && m.modified > 1500000000000000000,
    )

    // long names: one that needs a numbered short name, two that collide on it
    put(b"/long file name.txt", b"first")
    put(b"/long file name two.txt", b"second")
    put(b"/Mixed.Txt", b"mixed")
    put(b"/lower.txt", b"lower")
    put(b"/exactly13.abc", b"13")
    ok(
        b"long names",
        holds(b"/long file name.txt", b"first") && holds(b"/LONG FILE NAME TWO.TXT", b"second"),
    )

    // directories, a relative path under the current one
    fs::create_dir(OsStr::of("/dir"), 0o755)
    fs::create_dir(OsStr::of("/dir/sub"), 0o755)
    put(b"/dir/sub/deep.txt", b"deep")
    fs::set_current_dir(OsStr::of("/dir"))
    var cur = fs::current_dir()
    ok(
        b"current dir",
        same(cur.bytes(), b"/dir") && holds(b"sub/deep.txt", b"deep"),
    )

    fs::set_current_dir(OsStr::of("/"))

    // rename: in place, across directories, a directory, over a file
    fs::rename(OsStr::of("/lower.txt"), OsStr::of("/renamed.txt"), false)
    fs::rename(OsStr::of("/renamed.txt"), OsStr::of("/dir/moved.txt"), false)
    fs::rename(OsStr::of("/dir/sub"), OsStr::of("/sub2"), false)
    put(b"/victim.txt", b"old")
    fs::rename(OsStr::of("/Mixed.Txt"), OsStr::of("/victim.txt"), false)
    var refused = false
    try {
        fs::rename(OsStr::of("/hello.txt"), OsStr::of("/victim.txt"), true)
    } catch e: AlreadyExists {
        refused = true
    }

    ok(
        b"rename",
        !fs::exists(OsStr::of("/lower.txt"))
            && holds(b"/dir/moved.txt", b"lower")
            && holds(b"/sub2/deep.txt", b"deep")
            && holds(b"/victim.txt", b"mixed")
            && refused,
    )

    fs::rename(OsStr::of("/exactly13.abc"), OsStr::of("/EXACTLY13.ABC"), false)
    ok(b"case rename", holds(b"/exactly13.abc", b"13"))

    // truncate, grow with zeros, write past the end, append
    var t = fs::open(
        OsStr::of("/trunc.bin"),
        fs::OpenOptions { read: true, write: true, create: true },
    )

    handle::write(t.raw(), b"0123456789")
    fs::set_len(t.raw(), 4)
    fs::set_len(t.raw(), 6)
    fs::seek(t.raw(), 8, fs::Whence::Start)
    handle::write(t.raw(), b"X")
    handle::close(t)
    var a = fs::open(OsStr::of("/trunc.bin"), fs::OpenOptions { append: true })
    handle::write(a.raw(), b"!")
    handle::close(a)
    ok(b"truncate", holds(b"/trunc.bin", b"0123\x00\x00\x00\x00X!"))
    var z = fs::open(
        OsStr::of("/hello.txt"),
        fs::OpenOptions { write: true, truncate: true },
    )

    handle::close(z)
    ok(b"truncate on open", fs::size(OsStr::of("/hello.txt")) == 0)
    put(b"/hello.txt", b"hello again")

    // a file over many clusters, read back whole
    var big = fs::open(
        OsStr::of("/big.bin"),
        fs::OpenOptions { write: true, create: true },
    )

    var block: [u8; 1000]
    for var k: usize = 0; k < 1000; ++k {
        block[k] = (k % 251) as u8
    }

    for var r: usize = 0; r < 70; ++r {
        block[0] = r as u8
        var b: [const u8;] = block[0..1000]
        handle::write(big.raw(), b)
    }

    handle::close(big)
    var back = fs::open(OsStr::of("/big.bin"), fs::OpenOptions { read: true })
    var good              = fs::size(OsStr::of("/big.bin")) == 70000
    var chunk: [u8; 1000]
    for var r: usize = 0; r < 70 && good; ++r {
        var c: [u8;] = chunk[0..1000]
        var n: usize = 0
        while n < 1000 {
            var rest: [u8;] = c[n..1000]
            n += handle::read(back.raw(), &rest)
        }

        good = chunk[0] == r as u8 && chunk[999] == 246 && chunk[500] == 249
    }

    handle::close(back)
    ok(b"big file", good)

    // a directory past one cluster: forty long names
    fs::create_dir(OsStr::of("/many"), 0o755)
    var name: [u8; 32] = [
        0x2F, 0x6D, 0x61, 0x6E, 0x79, 0x2F, 0x61, 0x20,
        0x66, 0x69, 0x6C, 0x65, 0x20, 0x77, 0x69, 0x74,
        0x68, 0x20, 0x6C, 0x6F, 0x6E, 0x67, 0x20, 0x6E,
        0x61, 0x6D, 0x65, 0x20, 0x30, 0x30, 0x2E, 0x74,
    ]

    for var k: u8 = 0; k < 40; ++k {
        name[28] = 0x30 + k / 10
        name[29] = 0x30 + k % 10
        var p: [const u8;] = name[0..32]
        put(p, p[6..32])
    }

    var count  = 0
    var reader = fs::DirReader::open(OsStr::of("/many"))
    for e in reader {
        ++count
    }

    ok(
        b"big directory",
        count == 40 && holds(b"/many/a file with long name 39.t", b"a file with long name 39.t"),
    )

    // remove: a file, an empty directory; a full one refuses
    put(b"/gone.txt", b"bye")
    fs::remove_file(OsStr::of("/gone.txt"))
    var full = false
    try {
        fs::remove_dir(OsStr::of("/dir"))
    } catch e: IoError {
        full = e.kind == ErrorKind::DirectoryNotEmpty
    }

    fs::create_dir(OsStr::of("/empty"), 0o755)
    fs::remove_dir(OsStr::of("/empty"))
    ok(
        b"remove",
        !fs::exists(OsStr::of("/gone.txt")) && !fs::exists(OsStr::of("/empty")) && full,
    )

    // the errors
    var missing = false
    try {
        var h = fs::open(OsStr::of("/nope.txt"), fs::OpenOptions { read: true })
    } catch e: NotFound {
        missing = true
    }

    var isdir = false
    try {
        var h = fs::open(OsStr::of("/dir"), fs::OpenOptions { write: true })
    } catch e: IoError {
        isdir = e.kind == ErrorKind::IsADirectory
    }

    var busy = false
    var held = fs::open(OsStr::of("/hello.txt"), fs::OpenOptions { read: true })
    try {
        fs::remove_file(OsStr::of("/hello.txt"))
    } catch e: IoError {
        busy = e.kind == ErrorKind::Busy
    }

    handle::close(held)
    var badname = false
    try {
        put(b"/a:b.txt", b"x")
    } catch e: IoError {
        badname = e.kind == ErrorKind::InvalidFilename
    }

    ok(b"errors", missing && isdir && busy && badname)

    // the root's listing
    var root = fs::DirReader::open(OsStr::of("/"))
    for e in root {
        say(b"  ")
        say(e.name.bytes())
        say(if e.file_type == fs::FileType::Dir => b"/\n" else => b"\n")
    }
}

fn main() -> i32 {
    say(b"legacy fs:\n")
    try {
        steps()
    } catch e: NotFound {
        say(b"NotFound\n")
    } catch e: AlreadyExists {
        say(b"AlreadyExists\n")
    } catch e: PermissionDenied {
        say(b"PermissionDenied\n")
    } catch e: Unsupported {
        say(b"Unsupported\n")
    } catch e: IoError {
        say(b"IoError\n")
    }

    say(b"legacy fs done\n")
    return 0
}
