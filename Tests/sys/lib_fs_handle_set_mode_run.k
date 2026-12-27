// handle_set_mode sets the bits of the open file, not of whatever has its name
// by then, through a handle opened for reading too, and on a directory.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn mode_of(name: OsStr) panic(FsError!) -> u16 {
    return fs::metadata(name, false).mode
}

fn held_mode(h: handle::RawHandle) panic(FsError!) -> u16 {
    return fs::handle_metadata(h).mode
}

// Windows keeps one bit, so only that one is told there
fn is_mode(got: u16, want: u16) -> bool {
    eval if defined!(_WIN32) {
        return ((got & 0o222) != 0) == ((want & 0o222) != 0)
    } else {
        return got == want
    }
}

fn make(name: OsStr) panic(FsError!) -> handle::Handle {
    return fs::open(
        name,
        fs::OpenOptions { write: true, create_new: true, mode: 0o600 },
    )
}

fn run() panic(FsError!) -> i32 {
    const name  = OsStr::of("file")
    const moved = OsStr::of("moved")

    var made = make(name)
    fs::handle_set_mode(made.raw(), 0o775)
    if !is_mode(mode_of(name), 0o775) {
        return 1
    }

    fs::handle_set_mode(made.raw(), 0o444)
    if !is_mode(mode_of(name), 0o444) {
        return 2
    }

    // another file takes the name: the held one changes, the new one does not
    fs::rename(name, moved, false)
    var other = make(name)
    fs::handle_set_mode(made.raw(), 0o755)
    if !is_mode(held_mode(made.raw()), 0o755) || !is_mode(mode_of(moved), 0o755) {
        return 3
    }

    if !is_mode(mode_of(name), 0o600) {
        return 4
    }

    // a handle opened for reading, on a file that is read-only by now
    fs::handle_set_mode(made.raw(), 0o444)
    var reader = fs::open(moved, fs::OpenOptions {})
    fs::handle_set_mode(reader.raw(), 0o644)
    if !is_mode(mode_of(moved), 0o644) {
        return 5
    }

    eval if !defined!(_WIN32) {
        fs::create_dir(OsStr::of("dir"), 0o700)
        var dir = fs::open(
            OsStr::of("dir"),
            fs::OpenOptions { directory: true },
        )

        fs::handle_set_mode(dir.raw(), 0o750)
        if mode_of(OsStr::of("dir")) != 0o750 {
            return 6
        }
    }

    return 0
}

fn main() -> i32 {
    try {
        const dir: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
        if dir == null {
            return 99
        }

        fs::set_current_dir(dir.as_os_str())
        return run()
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
// RUN: %if sysroot-x86_64-linux-gnu && run-x86_64-linux-gnu %{ rm -rf %t.dir %t.exe && mkdir %t.dir && %kairo --sys-dir %t.sys --target=x86_64-linux-gnu %s -o %t.exe && env SYS_TEST_DIR=%t.dir %t.exe %}
