// A program that uses sys ignores SIGPIPE: a write to a pipe whose read
// end is closed raises BrokenPipe instead of a signal ending the program.
// A child started through sys::process gets SIGPIPE back at its default,
// so a shell that sends itself SIGPIPE dies by it.

import sys::error::*
import sys::handle
import sys::os_str::*
import sys::pipe
import sys::process

fn broken_pipe() -> i32 {
    try {
        var p = pipe::create(false)
        handle::close(p.read)
        try {
            handle::write(p.write.raw(), b"x")
            return 1
        } catch e: IoError {
            if e.kind != ErrorKind::BrokenPipe {
                return 2
            }
        } catch {
            return 3
        }
    } catch {
        return 4
    }

    return 0
}

fn child_default() -> i32 {
    const args: [OsStr; 2] = [OsStr::of("-c"), OsStr::of("kill -PIPE $$")]
    try {
        var c = process::start(
            process::Command { program: OsStr::of("sh"), args: args[0..2], env: null, cwd: null },
        )

        match c.wait() {
            case .Signaled(var signal) {
                if signal != 13 {
                    return 11
                }
            } default {
                return 12
            }
        }
    } catch {
        return 13
    }

    return 0
}

fn main() -> i32 {
    const r = broken_pipe()
    if r != 0 {
        return r
    }

    return child_default()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %s
