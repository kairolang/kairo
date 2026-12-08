// sys::tty's enter_raw turns off echo, line editing and signal keys on a
// terminal and restore puts the settings back; on a handle that is no
// terminal enter_raw raises. `script` gives the program a terminal.

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
    import os::posix::termios as posix_termios
    import os::posix::types as posix_types
}
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

// the local flags of the terminal on stdin
fn lflag() -> u32 {
    var t: posix_types::Termios
    if unsafe posix_libc::tcgetattr(0, unsafe &t) != 0 { return 0xFFFFFFFF }
    return t.c_lflag as u32
}

fn check() panic(FsError!) -> i32 {
    const input = handle::stdin()
    if !tty::is_terminal(input) { return 1 }
    const cooked = (posix_termios::ECHO | posix_termios::ICANON | posix_termios::ISIG) as u32
    if (lflag() & cooked) != cooked { return 2 }
    var saved = tty::enter_raw(input)
    if (lflag() & cooked) != 0 { return 3 }
    tty::restore(input, saved)
    if (lflag() & cooked) != cooked { return 4 }
    // the null device is no terminal
    var null_dev = fs::open(OsStr::of("/dev/null"), fs::OpenOptions { read: true })
    try {
        tty::enter_raw(null_dev.raw())
        return 5
    } catch e: IoError {
    }
    return 0
}

fn main() -> i32 {
    try {
        return check()
    } catch {
        return 100
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: script -qec %t.exe /dev/null
