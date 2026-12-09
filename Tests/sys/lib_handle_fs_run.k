// A file written through sys::handle is read back through it, and sys::fs sees the
// same file: its size and kind, a second name, the directory listing, and its removal.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn check(dir: OsStr) panic(FsError!) -> i32 {
    fs::set_current_dir(dir)
    const name = OsStr::of("note.txt")
    var h = fs::open_at(fs::cwd(), name, fs::OpenOptions { write: true, create_new: true })
    if handle::write(h.raw(), b"hello, sys") != 10 { return 1 }
    if handle::write_at(h.raw(), b"H", 0) != 1 { return 2 }
    handle::close(h)

    const m = fs::metadata(name, true)
    if m.size != 10 || m.file_type != fs::FileType::File { return 3 }
    if fs::size(name) != 10 || !fs::exists(name) { return 4 }

    var r = fs::open(name, fs::OpenOptions { read: true })
    var bytes: [u8; 32]
    var buf: [u8;] = bytes[0..32]
    const n = handle::read(r.raw(), &buf)
    if n != 10 || buf[0] != 0x48 || buf[9] != 0x73 { return 5 }
    if fs::seek(r.raw(), 7, fs::Whence::Start) != 7 { return 6 }
    if handle::read(r.raw(), &buf) != 3 || buf[0] != 0x73 { return 7 }
    if fs::handle_metadata(r.raw()).size != 10 { return 8 }

    fs::rename(name, OsStr::of("moved.txt"), true)
    if fs::exists(name) { return 9 }
    fs::create_dir(OsStr::of("sub"), 0o755)
    var files: i32 = 0
    var dirs: i32 = 0
    var reader = fs::DirReader::open(OsStr::of("."))
    for e in reader {
        if e.file_type == fs::FileType::Dir { dirs += 1 } else { files += 1 }
    }
    if files != 1 || dirs != 1 { return 10 }

    // Windows may keep a name that an open handle holds until the handle closes
    eval if defined!(_WIN32) {
        handle::close(r)
    }
    fs::remove_dir(OsStr::of("sub"))
    fs::remove_at(fs::cwd(), OsStr::of("moved.txt"), false)
    if fs::exists(OsStr::of("moved.txt")) { return 11 }
    // a second create_new of a name that is there is AlreadyExists, a missing file NotFound
    var again = fs::open(OsStr::of("twice.txt"), fs::OpenOptions { write: true, create_new: true })
    try {
        var clash = fs::open(OsStr::of("twice.txt"), fs::OpenOptions { write: true, create_new: true })
        return 12
    } catch e: AlreadyExists {
    }
    eval if defined!(_WIN32) {
        handle::close(again)
    }
    fs::remove_file(OsStr::of("twice.txt"))
    try {
        fs::remove_file(OsStr::of("twice.txt"))
        return 13
    } catch e: NotFound {
    }
    return 0
}

fn main() -> i32 {
    const dir: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
    if dir == null { return 100 }
    try {
        return check(dir.as_os_str())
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
