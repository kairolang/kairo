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

import module::cold
import module::error::*
import module::handle
import module::handle::RawHandle
import module::os_str::*

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::termios as posix_termios
    import os::posix::types as posix_types
}

eval if defined!(__UEFI__) {
    import os::uefi::image as efi_image
}

eval if backend!(legacy16, legacy) {
    import os::legacy::bda
}

eval if backend!(uefi, legacy16, legacy) {
    import module::standin::console as standin_console
}

eval if backend!(wasip2, wasi) {
    import module::standin::pipe as standin_pipe
}

eval if defined!(_WIN32) {
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as win_base
    import os::windows::winerror_error as winerror
}

/// A terminal window, in character cells.
pub struct Size {
    /// The width in columns.
    pub var cols: u16
    /// The height in rows.
    pub var rows: u16
}

/// Whether `h` is a terminal. A question, not an operation: a handle that
/// is closed or is no terminal is simply not one.
//@ posix, wasi: isatty(h) => r == 1
//@ windows: GetConsoleMode(h, out) => true
//@ uefi, legacy: => h.value >= 0 && h.value <= 2
//@ on any => false
pub fn is_terminal(h: RawHandle) -> bool

/// The window size of terminal `h`, or null when `h` is not a terminal. Not
/// on WASI.
//@ posix:   hand
//@ windows: GetConsoleScreenBufferInfo(h, out info) => window_size(info.srWindow.Left, info.srWindow.Top, info.srWindow.Right, info.srWindow.Bottom)
//@ uefi, legacy: hand
//@ wasi:    unavailable "WASI cannot ask a terminal its size"
//@ on any => null
pub fn size(h: RawHandle) -> Size?

/// Makes console `h` obey escape sequences (colours, cursor moves). Only a
/// Windows console needs asking; everywhere else this does nothing, and
/// the UEFI and BIOS consoles show no escape sequence.
//@ posix, wasi, uefi, legacy: nop
//@ windows: hand
pub fn enable_vt(h: RawHandle) panic(FsError!)

/// Writes UTF-8 `text` to `h` and returns the bytes taken. A Windows
/// console receives it as UTF-16, so it shows right in every code page;
/// any other handle receives the bytes as they are. With no OS a console
/// takes the text as handle's write does.
//@ posix, wasi: write(h, text)
//@ uefi, legacy: => handle::write(h, text)
//@ windows: hand
//@ wasi:    if standin_pipe::is_pipe(h.value) => handle::write(h, text)
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
pub fn write_text(h: RawHandle, text: [const u8;]) panic(FsError!) -> usize

/// The settings of a terminal as `enter_raw` found them, for `restore`.
pub struct Mode {
    priv var _saved: SavedMode
}

/// Puts terminal `h` in raw mode and returns the settings it replaced, for
/// `restore`. Each key then reaches the program as it is typed: no echo,
/// no line editing, no signal from Ctrl-C. On a POSIX terminal output is
/// no longer processed either, so a line ends with "\r\n". A Windows
/// console sends arrow and function keys as escape sequences. With no OS
/// the firmware or BIOS keyboard stops echoing and editing a line: keys
/// come as typed, the cursor keys as escape sequences, as from a terminal.
/// Not on WASI.
//@ posix, windows, uefi, legacy: hand
//@ wasi:    unavailable "WASI has no terminal modes"
pub fn enter_raw(h: RawHandle) panic(FsError!) -> Mode

/// Puts back the settings `enter_raw` returned. On a POSIX terminal input
/// not yet read is dropped.
//@ posix:   tcsetattr(h, TCSAFLUSH, unsafe &m._saved)
//@ windows: SetConsoleMode(h, m._saved)
//@ uefi, legacy: hand
//@ wasi:    unavailable "WASI has no terminal modes"
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
pub fn restore(h: RawHandle, m: Mode) panic(FsError!)

// --- by hand ----------------------------------------------------------------

eval if defined!(_WIN32) {
    priv type SavedMode = u32
} else if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv type SavedMode = posix_types::Termios
} else {
    priv type SavedMode = u8
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn size_posix(h: RawHandle) -> Size? {
        var ws: posix_types::Winsize
        if unsafe posix_libc::ioctl(
            h.value as i32,
            posix_misc::TIOCGWINSZ,
            unsafe (&ws as unsafe *void),
        ) != 0 {
            return null
        }

        return Size { cols: ws.ws_col, rows: ws.ws_row }
    }

    priv fn enter_raw_posix(h: RawHandle) panic(FsError!) -> Mode {
        var saved: posix_types::Termios
        if unsafe posix_libc::tcgetattr(h.value as i32, unsafe &saved) == -1 {
            cold::deny_search_if(cold::libc_code(), h.value as i32)
            cold::fs_errno_trap()
        }

        var raw = saved
        unsafe posix_libc::cfmakeraw(unsafe &raw)
        loop {
            if unsafe posix_libc::tcsetattr(
                h.value as i32,
                posix_termios::TCSAFLUSH,
                unsafe &raw,
            ) != -1 {
                break
            }

            cold::fs_errno_trap_intr()
        }

        return Mode { _saved: saved }
    }
}

eval if defined!(_WIN32) {
    priv fn window_size(left: i16, top: i16, right: i16, bottom: i16) -> Size {
        return Size { cols: (right - left + 1) as u16, rows: (bottom - top + 1) as u16 }
    }

    // Whether GetConsoleMode failed for a handle that is open but no console;
    // else the handle is not open at all, which stops the program.
    priv fn no_console(hh: unsafe *void) -> bool {
        unsafe win::SetLastError(0)
        if unsafe win::GetFileType(hh) == win_base::FILE_TYPE_UNKNOWN && cold::win_code() != 0 {
            cold::trap_misuse(cold::win_code())
        }

        return true
    }

    // Nothing to do for a handle that is no console, as on POSIX.
    priv fn enable_vt_windows(h: RawHandle) panic(FsError!) {
        const unsafe *hh       = unsafe (h.value as usize as win_types::HANDLE)
        var          mode: u32 = 0
        if unsafe win::GetConsoleMode(hh, unsafe &mode) == 0 {
            if no_console(hh) {
                return
            }
        }

        if (mode & win_misc::ENABLE_VIRTUAL_TERMINAL_PROCESSING) != 0 {
            return
        }

        if unsafe win::SetConsoleMode(
            hh,
            mode | win_misc::ENABLE_VIRTUAL_TERMINAL_PROCESSING,
        ) == 0 {
            cold::fs_bool_trap()
        }
    }

    // A handle that is no console raises, as tcgetattr's ENOTTY does.
    priv fn enter_raw_windows(h: RawHandle) panic(FsError!) -> Mode {
        const unsafe *hh       = unsafe (h.value as usize as win_types::HANDLE)
        var          mode: u32 = 0
        if unsafe win::GetConsoleMode(hh, unsafe &mode) == 0 {
            if no_console(hh) {
                cold::fail_fs(winerror::ERROR_INVALID_FUNCTION as i32)
            }
        }

        const off = win_misc::ENABLE_LINE_INPUT | win_misc::ENABLE_ECHO_INPUT | win_misc::ENABLE_PROCESSED_INPUT
        if unsafe win::SetConsoleMode(
            hh,
            (mode & ~off) | win_misc::ENABLE_VIRTUAL_TERMINAL_INPUT,
        ) == 0 {
            cold::fs_bool_trap()
        }

        return Mode { _saved: mode }
    }

    priv fn write_text_windows(h: RawHandle, text: [const u8;]) panic(FsError!) -> usize {
        if text.size() == 0 {
            return 0
        }

        const unsafe *hh       = unsafe (h.value as usize as win_types::HANDLE)
        var          mode: u32 = 0
        if unsafe win::GetConsoleMode(hh, unsafe &mode) == 0 {
            return handle::write(h, text)
        }

        // all of it or none: a console write does not stop inside a character
        var wide = WPath(OsStr::from_bytes(text), true)
        if wide.invalid() {
            return handle::write(h, text)
        }

        var done: u32 = 0
        if unsafe win::WriteConsoleW(
            hh,
            unsafe (wide.c_ptr() as unsafe *const void),
            wide.size() as u32,
            unsafe &done,
            &null,
        ) == 0 {
            cold::fs_bool_trap()
        }

        return text.size()
    }
}

eval if backend!(uefi, legacy16, legacy) {
    priv fn enter_raw_uefi(h: RawHandle) panic(FsError!) -> Mode {
        if h.value < 0 || h.value > 2 {
            cold::fail_fs(cold::invalid_input())
        }

        return Mode { _saved: standin_console::console_raw(true) as u8 }
    }

    priv fn restore_uefi(h: RawHandle, m: Mode) panic(FsError!) {
        standin_console::console_raw(m._saved != 0)
    }

    priv fn enter_raw_legacy(h: RawHandle) panic(FsError!) -> Mode {
        return enter_raw_uefi(h)
    }

    priv fn restore_legacy(h: RawHandle, m: Mode) panic(FsError!) {
        restore_uefi(h, m)
    }
}

eval if defined!(__UEFI__) {
    // the size of the text mode ConOut is in, from QueryMode
    priv fn size_uefi(h: RawHandle) -> Size? {
        const unsafe *st = efi_image::system_table()
        if h.value < 0 || h.value > 2 || st == &null {
            return null
        }

        unsafe {
            const unsafe *out = st->ConOut
            if out == &null {
                return null
            }

            var          cols: cold::EfiUintn = 0
            var          rows: cold::EfiUintn = 0
            const unsafe *cp                  = unsafe &cols
            const unsafe *rp                  = unsafe &rows
            var          ok                   = false
            cold::firmware(
                fn ()|out, cp, rp, *ok| {
                    *ok = unsafe out->QueryMode(
                        out,
                        out->Mode->Mode as cold::EfiUintn,
                        cp,
                        rp,
                    ) == 0
                },
            )

            if !ok {
                return null
            }

            return Size { cols: cols as u16, rows: rows as u16 }
        }
    }
}

eval if backend!(legacy16, legacy) {
    // the BIOS data area: columns at 0x44A, rows less one at 0x484, which
    // a BIOS older than the EGA leaves 0 for its 25 rows
    priv fn size_legacy(h: RawHandle) -> Size? {
        if h.value < 0 || h.value > 2 {
            return null
        }

        unsafe {
            const unsafe *area = bda::get()
            const rows = if area->video_rows_minus_one == 0 => 25 as u16
                         else => area->video_rows_minus_one as u16 + 1
            return Size { cols: area->video_columns, rows: rows }
        }
    }
}
