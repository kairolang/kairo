// sys::fs::copy copies a whole file: the bytes come out the same, a target
// that was there is emptied first, the permission bits follow, a copy of a
// file onto itself is refused and leaves the file whole, and a missing
// source is NotFound.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn fill(name: OsStr, n: usize) panic(FsError!) {
    var h = fs::open(name, fs::OpenOptions { write: true, create: true, truncate: true })
    var b: [u8]
    for var i: usize = 0; i < n; ++i {
        b.push((i * 7 % 251) as u8)
    }

    var view: [const u8;] = b
    var done: usize = 0
    while done < n {
        done += handle::write(h.raw(), view[done..n])
    }
}

// whether `name` holds the bytes fill wrote for `n`
fn same(name: OsStr, n: usize) panic(FsError!) -> bool {
    var h = fs::open(name, fs::OpenOptions { read: true })
    if fs::handle_metadata(h.raw()).size != n as u64 { return false }
    var buf = [u8]::with_size(n + 1)
    var got: usize = 0
    loop {
        var part: [u8;] = buf[got..(n + 1)]
        const k = handle::read(h.raw(), &part)
        if k == 0 { break }
        got += k
    }

    if got != n { return false }
    for var i: usize = 0; i < n; ++i {
        if buf[i] != (i * 7 % 251) as u8 { return false }
    }

    return true
}

fn check() panic(FsError!) -> i32 {
    const a = OsStr::of("a.bin")
    const b = OsStr::of("b.bin")
    // more than one copy_range call and more than the buffer
    fill(a, 100000)
    fs::set_mode(a, 0o640)
    if fs::copy(a, b) != 100000 { return 1 }
    if !same(b, 100000) { return 2 }
    // Windows keeps the read-only bit alone, as 0o666 or 0o444
    var want: u16 = 0o640
    eval if defined!(_WIN32) {
        want = 0o666
    }
    if fs::metadata(b, true).mode != want { return 3 }

    // onto a longer file: nothing of it is left
    fill(b, 300000)
    fill(a, 10)
    if fs::copy(a, b) != 10 { return 4 }
    if !same(b, 10) { return 5 }

    // an empty file
    fill(a, 0)
    if fs::copy(a, OsStr::of("c.bin")) != 0 { return 6 }
    if !same(OsStr::of("c.bin"), 0) { return 7 }

    // onto itself: refused, the file whole
    fill(a, 5000)
    try {
        fs::copy(a, a)
        return 8
    } catch e: IoError {
        if e.kind != ErrorKind::InvalidInput { return 9 }
    }
    if !same(a, 5000) { return 10 }

    try {
        fs::copy(OsStr::of("missing.bin"), b)
        return 11
    } catch e: NotFound {
    }

    return 0
}

fn main() -> i32 {
    const dir: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
    if dir == null { return 100 }
    try {
        fs::set_current_dir(dir.as_os_str())
        return check()
    } catch {
        return 101
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.dir %t.exe
