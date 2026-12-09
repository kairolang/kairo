// sys::poll on a regular file under Wine: a file opened for overlapped I/O is
// attached to the port, a write and a read at offsets finish as completions
// with their byte counts and tokens, a read at the end of the file finishes
// with 0 bytes, and the file holds what was written.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::poll
import sys::poll::Completion

// the one completion that comes: 1 finished, 2 failed, 3 other, 0 none
fn one(@inout p: poll::Poller, @inout o_bytes: usize, @inout o_key: usize, @inout o_token: usize) panic(NetError!) -> i32 {
    var got: [Completion] = []
    for var round: i32 = 0; round < 200 && got.size() == 0; ++round {
        p.wait(&got, 50000000)
    }

    if got.size() != 1 { return 0 }
    match got[0] {
        case .Finished(const key, const token, const bytes) {
            o_key = key
            o_token = token
            o_bytes = bytes
            return 1
        }
        case .Failed(const key, const token, const error) {
            return 2
        }
        default {
            return 3
        }
    }
}

fn check() panic(NetError!) -> i32 {
    var h = fs::open(OsStr::of("poll.bin"), fs::OpenOptions { read: true, write: true, create: true, truncate: true, overlapped: true })
    var p = poll::Poller::create()
    var src = poll::Source()
    var rec = poll::Op()
    unsafe p.attach(&src, h.raw(), 9)

    // two writes, the second ahead of the first in the file
    unsafe p.submit_write(&src, &rec, b"world", 6)
    var n: usize = 0
    var key: usize = 0
    var token: usize = 0
    if one(&p, &n, &key, &token) != 1 || n != 5 || key != 9 { return 1 }
    if token != (unsafe &rec) as usize { return 2 }
    unsafe p.submit_write(&src, &rec, b"hello ", 0)
    if one(&p, &n, &key, &token) != 1 || n != 6 { return 3 }
    if fs::handle_metadata(h.raw()).size != 11 { return 4 }

    var storage: [u8; 32]
    var buf: [u8;] = storage[0..32]
    unsafe p.submit_read(&src, &rec, &buf, 3)
    if one(&p, &n, &key, &token) != 1 || n != 8 { return 5 }
    if storage[0] != 0x6C || storage[7] != 0x64 { return 6 }

    // at the end of the file: no bytes, no error
    unsafe p.submit_read(&src, &rec, &buf, 11)
    if one(&p, &n, &key, &token) != 1 || n != 0 { return 7 }
    unsafe p.detach(&src)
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
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target=x86_64-windows-gnu %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.dir %wine %t.exe
