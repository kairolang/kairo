// std::fs behaves the same on every target with a file system: a round trip,
// a directory, an empty path and a missing file (fs_run.k reads a file longer
// than one read call takes). The program names its files relative to the current directory. The other targets
// run it from fs_portable_wine_run.k, fs_portable_wasi_run.k,
// fs_portable_wasip2_run.k, ../sys/uefi/std_fs_run.k and
// ../sys/legacy_fs/std_fs_run.k.

import std::fs
import std::io
import sys::fs as sys_fs
import sys::os_str::OsStr

fn round_trip() -> i32 {
    var big: [u8]
    for i in 0..1001 {
        big.push((i % 251) as u8)
    }

    if !fs::write("round.bin", big) {
        return 1
    }

    var back? = fs::read("round.bin")
    if !back? || back.size() != big.size() {
        return 2
    }

    for i in 0..back.size() {
        if back[i] != (i % 251) as u8 {
            return 3
        }
    }

    if !fs::write("round.bin", "short".bytes())
        || (fs::read_to_string("round.bin") ?? "") != "short" {
        return 4
    }

    return 0
}

// reading a directory is IsADirectory; the error of writing one depends on
// the target
fn directory(const path: string) -> i32 {
    if fs::read(path)? || fs::read_to_string(path)? || fs::write(path, "x".bytes()) {
        return 10
    }

    try {
        fs::try_read(path)
        return 11
    } catch e: fs::IoError {
        if e.kind != fs::ErrorKind::IsADirectory {
            return 12
        }
    } catch {
        return 13
    }

    try {
        fs::try_write(path, "x".bytes())
        return 14
    } catch { }

    return 0
}

fn absent(const path: string) -> i32 {
    if fs::read(path)? {
        return 20
    }

    try {
        fs::try_read(path)
        return 21
    } catch e: fs::NotFound { } catch {
        return 22
    }

    return 0
}

fn empty_path() -> i32 {
    if fs::write("", "x".bytes()) {
        return 30
    }

    try {
        fs::try_write("", "x".bytes())
        return 31
    } catch e: fs::NotFound { } catch {
        return 32
    }

    return absent("")
}

fn main() -> i32 {
    // an earlier run on the same volume may have left it
    try {
        sys_fs::create_dir(OsStr::of("sub"), 0o755)
    } catch { }

    var rc = round_trip()
    if rc == 0 {
        rc = directory("sub")
    }

    if rc == 0 {
        rc = directory(".")
    }

    if rc == 0 {
        rc = absent("missing")
    }

    if rc == 0 {
        rc = empty_path()
    }

    io::println(f"fs portable: {rc}")
    io::println("fs portable done")
    return rc
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.d %t.exe
// RUN: mkdir %t.d
// RUN: %kairo %s -o %t.exe
// RUN: cd %t.d && %t.exe | %FileCheck %s
// CHECK: fs portable: 0
