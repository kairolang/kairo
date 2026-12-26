// std::fs::read goes on to the end of the file, whatever size the file system
// reports: a file of /proc says 0, and a named pipe delivers its bytes in two
// parts. A file the process may not open raises PermissionDenied.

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
// RUN: (printf 'first '; sleep 0.2; printf second) > %t.d/pipe & cd %t.d && %t.exe | %FileCheck %s
// CHECK: ok
