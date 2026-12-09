// sys::tty under Wine on a program whose three handles are no console: none
// is a terminal, size has nothing to answer, write_text hands UTF-8 over as
// bytes and says how many, enable_vt does nothing, enter_raw on the null
// device raises, and the null handle is no terminal. A real console (UTF-16
// output, enable_vt, raw mode) needs a console window, which a Wine run
// through a pipe does not have.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn check() panic(FsError!) -> i32 {
    if tty::is_terminal(handle::stdin()) || tty::is_terminal(handle::stdout()) || tty::is_terminal(handle::stderr()) { return 1 }
    if tty::size(handle::stdout()) != null { return 2 }
    if tty::is_terminal(handle::RawHandle { value: 0 }) { return 3 }

    // "é" is two bytes of UTF-8 on the way out
    const text = b"tty \xC3\xA9 ok\n"
    if tty::write_text(handle::stdout(), text) != text.size() { return 4 }

    // no console, nothing to ask for: as on POSIX
    tty::enable_vt(handle::stdout())

    var nul = fs::open(OsStr::of("NUL"), fs::OpenOptions { read: true, write: true })
    if tty::is_terminal(nul.raw()) { return 5 }
    try {
        tty::enter_raw(nul.raw())
        return 6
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
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target=x86_64-windows-gnu %s -o %t.exe
// RUN: %wine %t.exe | %FileCheck %s
// CHECK: tty {{.*}} ok
