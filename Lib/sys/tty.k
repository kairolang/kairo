/// --- The Kairo Project ------------------------------ Lib/sys/tty.k --- ///
///
///   sys::tty: terminals. Whether a handle is one, how large its window is,
///   and writing text to it so a Windows console shows it right whatever its
///   code page.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::error::*
import module::handle
import module::handle::RawHandle
import module::os_str::*
import module::cold

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
    import os::posix::misc as posix_misc
}
eval if defined!(_WIN32) {
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::misc as win_misc
}

/// A terminal window, in character cells.
pub struct Size {
    pub var cols: u16
    pub var rows: u16
}

/// Whether `h` is a terminal. A question, not an operation: a handle that
/// is closed or is no terminal is simply not one.
//@ posix:   isatty(h) => r == 1
//@ windows: GetConsoleMode(h, out) => true
//@ on any => false
pub fn is_terminal(h: RawHandle) -> bool

/// The window size of terminal `h`, or null when `h` is not a terminal.
//@ posix:   hand
//@ windows: GetConsoleScreenBufferInfo(h, out info) => window_size(info.srWindow.Left, info.srWindow.Top, info.srWindow.Right, info.srWindow.Bottom)
//@ on any => null
pub fn size(h: RawHandle) -> Size?

/// Makes console `h` obey escape sequences (colours, cursor moves). Only a
/// Windows console needs asking; everywhere else this does nothing.
//@ posix:   nop
//@ windows: hand
pub fn enable_vt(h: RawHandle) panic(FsError!)

/// Writes UTF-8 `text` to `h` and returns the bytes taken. A Windows
/// console receives it as UTF-16, so it shows right in every code page;
/// any other handle receives the bytes as they are.
//@ posix:   write(h, text)
//@ windows: hand
pub fn write_text(h: RawHandle, text: [const u8;]) panic(FsError!) -> usize

// --- by hand ----------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn size_posix(h: RawHandle) -> Size? {
        var ws: posix_types::Winsize
        if unsafe posix_libc::ioctl(h.value as i32, posix_misc::TIOCGWINSZ, unsafe (&ws as unsafe *void)) != 0 { return null }
        return Size { cols: ws.ws_col, rows: ws.ws_row }
    }
}

eval if defined!(_WIN32) {
    priv fn window_size(left: i16, top: i16, right: i16, bottom: i16) -> Size {
        return Size { cols: (right - left + 1) as u16, rows: (bottom - top + 1) as u16 }
    }

    priv fn enable_vt_windows(h: RawHandle) panic(FsError!) {
        const unsafe *hh = unsafe (h.value as usize as win_types::HANDLE)
        var mode: u32 = 0
        if unsafe win::GetConsoleMode(hh, unsafe &mode) == 0 { cold::fs_bool_trap() }
        if (mode & win_misc::ENABLE_VIRTUAL_TERMINAL_PROCESSING) != 0 { return }
        if unsafe win::SetConsoleMode(hh, mode | win_misc::ENABLE_VIRTUAL_TERMINAL_PROCESSING) == 0 { cold::fs_bool_trap() }
    }

    priv fn write_text_windows(h: RawHandle, text: [const u8;]) panic(FsError!) -> usize {
        if text.size() == 0 { return 0 }
        const unsafe *hh = unsafe (h.value as usize as win_types::HANDLE)
        var mode: u32 = 0
        if unsafe win::GetConsoleMode(hh, unsafe &mode) == 0 { return handle::write(h, text) }
        // all of it or none: a console write does not stop inside a character
        var wide = WPath(OsStr::from_bytes(text))
        if wide.invalid() { return handle::write(h, text) }
        var done: u32 = 0
        if unsafe win::WriteConsoleW(hh, unsafe (wide.c_ptr() as unsafe *const void), wide.size() as u32, unsafe &done, &null) == 0 {
            cold::fs_bool_trap()
        }
        return text.size()
    }
}
