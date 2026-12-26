// std::fs reads and writes whole files: each function and its try_ form, a file
// larger than one read, an empty file, every byte value, text that is not UTF-8,
// and the error each failing case raises.

import std::fs
import std::io

fn same(a: [const u8;], b: [const u8;]) -> bool {
    if a.size() != b.size() {
        return false
    }

    for i in 0..a.size() {
        if a[i] != b[i] {
            return false
        }
    }

    return true
}

// a missing file, a missing parent directory, a directory and a path with a zero byte
fn errors() -> i32 {
    if fs::read("missing")? || fs::read_to_string("missing")? {
        return 1
    }

    var seen = 0
    try {
        fs::try_read("missing")
    } catch e: fs::NotFound {
        seen += 1
    } catch { }

    try {
        fs::try_read_to_string("missing")
    } catch e: fs::NotFound {
        seen += 1
    } catch { }

    try {
        fs::try_write("no/such/parent", "x".bytes())
    } catch e: fs::NotFound {
        seen += 1
    } catch { }

    try {
        fs::try_read("")
    } catch e: fs::NotFound {
        seen += 1
    } catch { }

    if seen != 4 || fs::write("no/such/parent", "x".bytes()) {
        return 2
    }

    if fs::read("sub")? || fs::write("sub", "x".bytes()) {
        return 3
    }

    try {
        fs::try_read("sub")
        return 4
    } catch e: fs::IoError {
        if e.kind != fs::ErrorKind::IsADirectory {
            return 5
        }
    } catch {
        return 6
    }

    try {
        fs::try_write("sub", "x".bytes())
        return 7
    } catch e: fs::IoError {
        if e.kind != fs::ErrorKind::IsADirectory {
            return 8
        }
    } catch {
        return 9
    }

    // the path is not cut at the zero byte: "kept" stays as it was
    if !fs::write("kept", "kept".bytes()) {
        return 10
    }

    if fs::write("kept\x00tail", "x".bytes()) || fs::read("kept\x00tail")? {
        return 11
    }

    if (fs::read_to_string("kept") ?? "") != "kept" {
        return 12
    }

    try {
        fs::try_read("kept\x00tail")
        return 13
    } catch e: fs::IoError {
        if e.kind != fs::ErrorKind::InvalidInput {
            return 14
        }
    } catch {
        return 15
    }

    return 0
}

fn contents() panic(
    fs::NotFound,
    fs::AlreadyExists,
    fs::PermissionDenied,
    fs::Unsupported,
    fs::IoError,
    Utf8Error,
) -> i32 {
    // several reads long, and no multiple of the read size
    var big: [u8]
    for i in 0..200001 {
        big.push((i % 251) as u8)
    }

    fs::try_write("big", big)
    if !same(fs::try_read("big"), big) {
        return 20
    }

    var back? = fs::read("big")
    if !back? || !same(back, big) {
        return 21
    }

    // an existing file is cut to what is written
    if !fs::write("big", "short".bytes()) {
        return 22
    }

    if fs::try_read_to_string("big") != "short" {
        return 23
    }

    var empty: [u8]
    fs::try_write("empty", empty)
    var none? = fs::read("empty")
    if !none? || none.size() != 0 {
        return 24
    }

    var text? = fs::read_to_string("empty")
    if !text? || text.size() != 0 {
        return 25
    }

    if fs::try_read("empty").size() != 0 {
        return 26
    }

    if fs::try_read_to_string("empty").size() != 0 {
        return 27
    }

    var every: [u8]
    for i in 0..256 {
        every.push(i as u8)
    }

    if !fs::write("every", every) {
        return 28
    }

    if !same(fs::try_read("every"), every) {
        return 29
    }

    // those bytes are not UTF-8: no text, and Utf8Error rather than an IoError
    if fs::read_to_string("every")? {
        return 30
    }

    try {
        fs::try_read_to_string("every")
        return 31
    } catch e: Utf8Error { } catch {
        return 32
    }

    // UTF-8 past ASCII, a byte order mark and a zero byte are kept as they are
    const odd = "\ufeffna\u00efve \u2603\x00\r\n"
    fs::try_write("odd", odd.bytes())
    if fs::try_read_to_string("odd") != odd {
        return 33
    }

    return 0
}

fn main() -> i32 {
    var rc = errors()
    if rc == 0 {
        try {
            rc = contents()
        } catch {
            rc = 99
        }
    }

    io::println(f"rc {rc}")
    return rc
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.d %t.exe
// RUN: mkdir -p %t.d/sub
// RUN: %kairo %s -o %t.exe
// RUN: cd %t.d && %t.exe | %FileCheck %s
// CHECK: rc 0
