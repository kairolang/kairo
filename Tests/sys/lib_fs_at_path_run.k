// The sys::fs calls that take a directory handle apply a relative path the way
// the plain calls do, "." and ".." and several parts included, and raise
// NotADirectory for a handle that is no directory.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn put(name: OsStr) panic(FsError!) {
    var h = fs::open(name, fs::OpenOptions { write: true, create: true })
    if handle::write(h.raw(), b"data") != 4 {
        crash!("put: short write")
    }
}

fn size_at(dir: handle::RawHandle, name: OsStr) panic(FsError!) -> u64 {
    return fs::metadata_at(dir, name, true).size
}

// in its own scope: an open handle delays a removal on Windows
fn read_at(dir: handle::RawHandle, name: OsStr) panic(FsError!) -> usize {
    var h           = fs::open_at(dir, name, fs::OpenOptions { })
    var store       = [u8]::with_size(8)
    var buf:  [u8;] = store
    return handle::read(h.raw(), &buf)
}

fn not_a_dir(dir: handle::RawHandle, name: OsStr) panic(FsError!) -> bool {
    try {
        var h = fs::open_at(dir, name, fs::OpenOptions { })
    } catch e: IoError {
        return e.kind == ErrorKind::NotADirectory
    }

    return false
}

fn check() panic(FsError!) -> i32 {
    fs::create_dir(OsStr::of("dir"), 0o755)
    fs::create_dir(OsStr::of("dir/sub"), 0o755)
    put(OsStr::of("dir/sub/file"))
    put(OsStr::of("dir/file"))
    var d = fs::open(OsStr::of("dir"), fs::OpenOptions { directory: true })

    if size_at(d.raw(), OsStr::of("sub/file")) != 4 || size_at(d.raw(), OsStr::of("./file")) != 4 {
        return 1
    }

    if size_at(d.raw(), OsStr::of("sub/../file")) != 4 {
        return 2
    }

    // a WASI runtime lets no path under a handle lead out of it
    eval if !defined!(__wasi__) {
        if size_at(d.raw(), OsStr::of("../dir/file")) != 4 {
            return 7
        }
    }

    if read_at(d.raw(), OsStr::of("./sub/./file")) != 4 {
        return 3
    }

    fs::rename_at(
        d.raw(),
        OsStr::of("sub/file"),
        d.raw(),
        OsStr::of("./sub/moved"),
        false,
    )

    fs::remove_at(d.raw(), OsStr::of("sub/moved"), false)
    if fs::exists(OsStr::of("dir/sub/file")) || fs::exists(OsStr::of("dir/sub/moved")) {
        return 4
    }

    // an empty name is no entry, and not the directory itself
    fs::create_dir(OsStr::of("kept"), 0o755)
    var k = fs::open(OsStr::of("kept"), fs::OpenOptions { directory: true })
    try {
        fs::remove_at(k.raw(), OsStr::of(""), true)
        return 11
    } catch e: NotFound { }

    try {
        fs::metadata_at(k.raw(), OsStr::of(""), true)
        return 12
    } catch e: NotFound { }

    try {
        var h = fs::open_at(k.raw(), OsStr::of(""), fs::OpenOptions { })
        return 13
    } catch e: NotFound { }

    var f = fs::open(OsStr::of("dir/file"), fs::OpenOptions { })
    if !not_a_dir(f.raw(), OsStr::of("under")) {
        return 5
    }

    if !not_a_dir(f.raw(), OsStr::of("../file")) {
        return 6
    }

    try {
        fs::metadata_at(f.raw(), OsStr::of("under"), true)
        return 8
    } catch e: IoError {
        if e.kind != ErrorKind::NotADirectory {
            return 8
        }
    }

    try {
        fs::remove_at(f.raw(), OsStr::of("under"), false)
        return 9
    } catch e: IoError {
        if e.kind != ErrorKind::NotADirectory {
            return 9
        }
    }

    try {
        fs::rename_at(f.raw(), OsStr::of("a"), d.raw(), OsStr::of("b"), false)
        return 10
    } catch e: IoError {
        if e.kind != ErrorKind::NotADirectory {
            return 10
        }
    }

    return 0
}

fn main() -> i32 {
    // a WASI runtime preopens the directory as /data
    var dir: OsString = OsString::from_bytes(b"/data")
    eval if !defined!(__wasi__) {
        const named: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
        if named == null {
            return 100
        }

        dir = OsString::from_bytes(named.as_os_str().bytes())
    }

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
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.dir %t.exe
