// A zero byte inside a path is InvalidInput on every OS, before any call is
// made: open, metadata, create_dir and remove_file all say so, and so does
// an environment name with a zero byte. Bytes that are no UTF-8 are a name on
// POSIX (the file is made, listed as the same bytes and removed); on Windows,
// where a name is UTF-16, they are InvalidFilename.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

const BAD: [const u8;] = b"a\x00b"
// not UTF-8, and not WTF-8 either
const RAW: [const u8;] = b"r\xFF\xFEz"

fn is_invalid(e: IoError) -> bool {
    return e.kind == ErrorKind::InvalidInput
}

fn check() panic(SpawnError!, FsError!) -> i32 {
    const bad = OsStr::from_bytes(BAD)
    try {
        fs::open(bad, fs::OpenOptions { read: true })
        return 1
    } catch e: IoError {
        if !is_invalid(e) { return 2 }
    }

    try {
        fs::metadata(bad, true)
        return 3
    } catch e: IoError {
        if !is_invalid(e) { return 4 }
    }

    try {
        fs::create_dir(bad, 0o755)
        return 5
    } catch e: IoError {
        if !is_invalid(e) { return 6 }
    }

    try {
        fs::remove_file(bad)
        return 7
    } catch e: IoError {
        if !is_invalid(e) { return 8 }
    }

    try {
        unsafe env::set(bad, OsStr::of("x"))
        return 9
    } catch e: IoError {
        if !is_invalid(e) { return 10 }
    }

    return raw_names()
}

eval if defined!(_WIN32) {
    fn raw_names() panic(SpawnError!, FsError!) -> i32 {
        const raw = OsStr::from_bytes(RAW)
        try {
            fs::open(raw, fs::OpenOptions { write: true, create: true })
            return 20
        } catch e: IoError {
            if e.kind != ErrorKind::InvalidFilename { return 21 }
        }

        try {
            unsafe env::set(raw, OsStr::of("x"))
            return 22
        } catch e: IoError {
            if e.kind != ErrorKind::InvalidFilename { return 23 }
        }

        return 0
    }
} else {
    fn raw_names() panic(SpawnError!, FsError!) -> i32 {
        const raw = OsStr::from_bytes(RAW)
        var h = fs::open(raw, fs::OpenOptions { write: true, create_new: true })
        handle::close(h)
        if !fs::exists(raw) { return 24 }
        var found: i32 = 0
        var reader = fs::DirReader::open(OsStr::of("."))
        for e in reader {
            const n = e.name.bytes()
            if n.size() == RAW.size() && n[1] == 0xFF && n[2] == 0xFE { found += 1 }
        }

        if found != 1 { return 25 }
        fs::remove_file(raw)
        if fs::exists(raw) { return 26 }
        return 0
    }
}

fn main() -> i32 {
    const dir: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
    if dir == null { return 100 }
    try {
        fs::set_current_dir(dir.as_os_str())
        return check()
    } catch {
        return 100
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.dir %t.exe
