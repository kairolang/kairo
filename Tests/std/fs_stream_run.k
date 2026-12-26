// std::fs::read goes on to the end of the file, whatever size the file system
// reports: a file of /proc says 0, and a named pipe delivers its bytes in two
// parts. A file the process may not open raises PermissionDenied, and a write
// that fails after the open is reported.

import std::fs
import std::io

fn main() -> i32 {
    var version = fs::read_to_string("/proc/version") ?? ""
    if !version.starts_with("Linux version") {
        return 1
    }

    var piped = fs::read_to_string("pipe") ?? ""
    if piped != "first second" {
        return 2
    }

    // the shell makes "locked" only for a user the permission bits bind
    var seen = 0
    try {
        fs::try_read("locked")
    } catch e: fs::PermissionDenied {
        seen = 1
    } catch e: fs::NotFound {
        seen = 2
    } catch { }

    if seen == 0 {
        return 3
    }

    if seen == 1 {
        if fs::read("locked")? || fs::write("locked", "x".bytes()) {
            return 4
        }

        try {
            fs::try_write("locked", "x".bytes())
            return 5
        } catch e: fs::PermissionDenied { } catch {
            return 6
        }
    }

    // writing a directory, and a device that is full: the open succeeds there
    // and the write fails
    try {
        fs::try_write(".", "x".bytes())
        return 7
    } catch e: fs::IoError {
        if e.kind != fs::ErrorKind::IsADirectory {
            return 8
        }
    } catch {
        return 9
    }

    if fs::write("/dev/full", "x".bytes()) {
        return 10
    }

    try {
        fs::try_write("/dev/full", "x".bytes())
        return 11
    } catch e: fs::IoError {
        if e.kind != fs::ErrorKind::StorageFull {
            return 12
        }
    } catch {
        return 13
    }

    io::println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.d %t.exe
// RUN: mkdir -p %t.d
// RUN: %kairo %s -o %t.exe
// RUN: mkfifo %t.d/pipe
// RUN: if test "$(id -u)" != 0; then echo x > %t.d/locked && chmod 000 %t.d/locked; fi
// The writer and the program have a time limit each: a program that never
// opens the pipe fails the test and does not leave the writer waiting.
// RUN: timeout 30 sh -c '{ printf "first "; sleep 0.2; printf second; } > %t.d/pipe' > /dev/null 2>&1 & cd %t.d && timeout 60 %t.exe | %FileCheck %s
// CHECK: ok
