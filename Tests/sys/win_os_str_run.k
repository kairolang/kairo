// OsStr over UTF-16 under Wine: text with two- and four-byte characters goes
// into an environment variable and a file name and comes back as the same
// bytes, an unpaired surrogate (WTF-8) survives an environment value, bytes
// that are no WTF-8 are refused before the call, and a name given to the
// environment is a name, not a path.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

// "café \u{1F600}" in UTF-8
const TEXT: [const u8;] = b"caf\xC3\xA9 \xF0\x9F\x98\x80"
// an unpaired high surrogate between two letters, as WTF-8
const LONE: [const u8;] = b"a\xED\xA0\x80b"

fn same(got: OsString?, want: [const u8;]) -> bool {
    if got == null { return false }
    const b = got.bytes()
    if b.size() != want.size() { return false }
    for var i: usize = 0; i < want.size(); ++i {
        if b[i] != want[i] { return false }
    }

    return true
}

fn names() panic(FsError!) -> i32 {
    var file: [u8] = []
    for c in b"f-" { file.push(c) }
    for c in TEXT { file.push(c) }
    var view: [const u8;] = file
    var h = fs::open(OsStr::from_bytes(view), fs::OpenOptions { write: true, create_new: true })
    handle::close(h)
    if !fs::exists(OsStr::from_bytes(view)) { return 10 }

    var found: i32 = 0
    var reader = fs::DirReader::open(OsStr::of("."))
    for e in reader {
        const n = e.name.bytes()
        if n.size() == view.size() {
            var eq = true
            for var i: usize = 0; i < n.size(); ++i {
                if n[i] != view[i] { eq = false }
            }
            if eq { found += 1 }
        }
    }

    if found != 1 { return 11 }
    fs::remove_file(OsStr::from_bytes(view))
    return 0
}

fn check() panic(SpawnError!, FsError!) -> i32 {
    const name = OsStr::of("SYS_OS_STR_TEST")
    unsafe env::set(name, OsStr::from_bytes(TEXT))
    if !same(env::get(name), TEXT) { return 1 }
    unsafe env::set(name, OsStr::from_bytes(LONE))
    if !same(env::get(name), LONE) { return 2 }
    // a value that is a short relative name stays what it is
    unsafe env::set(name, OsStr::of("rel"))
    if !same(env::get(name), b"rel") { return 3 }
    unsafe env::set(name, null)
    if env::get(name) != null { return 4 }

    // a name with a character outside the BMP
    unsafe env::set(OsStr::from_bytes(TEXT), OsStr::of("v"))
    if !same(env::get(OsStr::from_bytes(TEXT)), b"v") { return 5 }
    unsafe env::set(OsStr::from_bytes(TEXT), null)

    // not WTF-8: refused, whatever the call
    try {
        unsafe env::set(name, OsStr::from_bytes(b"\xFF\xFE"))
        return 6
    } catch e: IoError {
    }

    return names()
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
