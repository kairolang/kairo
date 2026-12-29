// Every sys::fs call that takes a path raises NotFound for an empty one, on
// every target: an empty path names nothing, the current directory included.
// (The UEFI and BIOS runs: uefi/empty_path_run.k, legacy_fs/empty_path_run.k.)

import std::io
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::OsStr

priv eval CALLS: i32 = 19

priv fn call(i: i32) panic(FsError!) -> string {
    const empty = OsStr::of("")
    const file  = OsStr::of("x")
    match i {
        case 0 {
            fs::open(empty, fs::OpenOptions { read: true })
            return "open to read"
        } case 1 {
            fs::open(empty, fs::OpenOptions { write: true, create: true })
            return "open to write"
        } case 2 {
            fs::open_at(fs::cwd(), empty, fs::OpenOptions { read: true })
            return "open_at"
        } case 3 {
            fs::metadata(empty, true)
            return "metadata"
        } case 4 {
            fs::metadata_at(fs::cwd(), empty, true)
            return "metadata_at"
        } case 5 {
            fs::file_type(empty, true)
            return "file_type"
        } case 6 {
            fs::size(empty)
            return "size"
        } case 7 {
            fs::create_dir(empty, 0o777)
            return "create_dir"
        } case 8 {
            fs::create_dir_at(fs::cwd(), empty, 0o777)
            return "create_dir_at"
        } case 9 {
            fs::remove_file(empty)
            return "remove_file"
        } case 10 {
            fs::remove_dir(empty)
            return "remove_dir"
        } case 11 {
            fs::remove_at(fs::cwd(), empty, false)
            return "remove_at"
        } case 12 {
            fs::rename(empty, OsStr::of("y"), false)
            return "rename from"
        } case 13 {
            fs::rename(file, empty, false)
            return "rename to"
        } case 14 {
            fs::canonicalize(empty)
            return "canonicalize"
        } case 15 {
            fs::set_current_dir(empty)
            return "set_current_dir"
        } case 16 {
            fs::copy(empty, OsStr::of("y"))
            return "copy from"
        } case 17 {
            fs::copy(file, empty)
            return "copy to"
        } case 18 {
            fs::DirReader::open(empty)
            return "read a directory"
        } default {
            return "none"
        }
    }
}

fn main() -> i32 {
    var wrong: i32 = 0
    try {
        var f = fs::open(
            OsStr::of("x"),
            fs::OpenOptions { write: true, create: true },
        )

        handle::write(f.raw(), b"x")
    } catch {
        io::println("cannot make x")
        return 1
    }

    for i in 0..CALLS {
        try {
            const name = call(i)
            io::println(f"{i} {name}: succeeded")
            wrong += 1
        } catch e: NotFound { } catch e: IoError {
            io::println(f"{i}: IoError code {e.code}")
            wrong += 1
        } catch {
            io::println(f"{i}: another error")
            wrong += 1
        }
    }

    if fs::exists(OsStr::of("")) {
        io::println("exists: true")
        wrong += 1
    }

    io::println(f"empty path: {wrong} wrong")
    return wrong
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: cd %t.dir && %t.exe | %FileCheck %s
// CHECK: empty path: 0 wrong
