// sys::fs's set_times sets a file's modification time and leaves a null one
// alone; lock and try_lock make a second open of the same file wait or fail
// until unlock; copy_range copies bytes between two open files and answers
// 0 at the end.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn times() panic(FsError!) -> i32 {
    const name = OsStr::of("times.txt")
    var h = fs::open(name, fs::OpenOptions { write: true, create_new: true })
    // 2001-09-09 01:46:40.000000123 UTC; Windows keeps 100 ns steps
    var step: i64 = 7
    var extra: i64 = 123
    eval if defined!(_WIN32) {
        step  = 700
        extra = 100
    }
    const when: i64 = 1000000000000000000 + extra
    fs::set_times(h.raw(), null, when)
    const m = fs::handle_metadata(h.raw())
    if m.modified != when { return 1 }
    const before = m.accessed
    fs::set_times(h.raw(), when - step, null)
    const n = fs::handle_metadata(h.raw())
    if n.accessed != when - step || n.modified != when { return 2 }
    if before == n.accessed { return 3 }
    // before 1970: the nanoseconds stay positive
    fs::set_times(h.raw(), null, -1500000000)
    if fs::metadata(name, true).modified != -1500000000 { return 4 }
    return 0
}

fn locks() panic(FsError!) -> i32 {
    const name = OsStr::of("locks.txt")
    var a = fs::open(name, fs::OpenOptions { write: true, create_new: true })
    var b = fs::open(name, fs::OpenOptions { read: true })
    fs::lock(a.raw(), fs::LockKind::Exclusive)
    if fs::try_lock(b.raw(), fs::LockKind::Shared) { return 10 }
    if fs::try_lock(b.raw(), fs::LockKind::Exclusive) { return 11 }
    fs::unlock(a.raw())
    if !fs::try_lock(b.raw(), fs::LockKind::Shared) { return 12 }
    // two shared locks sit side by side; an exclusive one waits for both
    if !fs::try_lock(a.raw(), fs::LockKind::Shared) { return 13 }
    var c = fs::open(name, fs::OpenOptions { read: true })
    if fs::try_lock(c.raw(), fs::LockKind::Exclusive) { return 14 }
    fs::unlock(a.raw())
    fs::unlock(b.raw())
    if !fs::try_lock(c.raw(), fs::LockKind::Exclusive) { return 15 }
    fs::unlock(c.raw())
    fs::lock(b.raw(), fs::LockKind::Shared)
    fs::unlock(b.raw())
    return 0
}

fn copies() panic(FsError!) -> i32 {
    var from = fs::open(OsStr::of("from.txt"), fs::OpenOptions { read: true, write: true, create_new: true })
    if handle::write(from.raw(), b"0123456789abcdef") != 16 { return 20 }
    fs::seek(from.raw(), 4, fs::Whence::Start)
    var to = fs::open(OsStr::of("to.txt"), fs::OpenOptions { read: true, write: true, create_new: true })
    if fs::copy_range(from.raw(), to.raw(), 5) != 5 { return 21 }
    // the rest, asked for in one call larger than the file
    var got: usize = 0
    var n = fs::copy_range(from.raw(), to.raw(), 1000)
    while n != 0 {
        got += n
        n = fs::copy_range(from.raw(), to.raw(), 1000)
    }

    if got != 7 { return 22 }
    if fs::handle_metadata(to.raw()).size != 12 { return 23 }
    fs::seek(to.raw(), 0, fs::Whence::Start)
    var bytes: [u8; 16]
    var buf: [u8;] = bytes[0..16]
    if handle::read(to.raw(), &buf) != 12 || buf[0] != 0x34 || buf[11] != 0x66 { return 24 }
    return 0
}

fn main() -> i32 {
    const dir: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
    if dir == null { return 100 }
    try {
        fs::set_current_dir(dir.as_os_str())
        const t = times()
        if t != 0 { return t }
        const l = locks()
        if l != 0 { return l }
        return copies()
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
