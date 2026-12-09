/// --- The Kairo Project ----------------------- Lib/os/windows_crt.k --- ///
///
///   The C runtime calls os::windows binds, kept apart from the Win32
///   API in `sys` because they go through the CRT (the UCRT, or msvcrt on
///   older mingw-w64): `exit` runs the CRT's atexit handlers and flushes its
///   streams before ExitProcess, which C++ code linked into the program
///   relies on; errno is the CRT's per-thread error, set by CRT calls only.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(_WIN32) {
    ffi "c++" import "../include/windows.hh" as c

    /// The CRT's errno of the calling thread (not GetLastError).
    pub inline fn err() -> i32 {
        return c::os::err()
    }

    pub inline fn set_err(e: i32) {
        c::os::set_err(e)
    }

    /// The OS handle CRT fd `fd` holds; -1 when fd is not open, -2 when it
    /// is a standard fd with no handle (a program with no console).
    pub inline fn get_osfhandle(fd: i32) -> isize {
        return c::_get_osfhandle(fd)
    }

    /// A new CRT fd that owns `handle`; -1 with errno on failure.
    pub inline fn open_osfhandle(handle: isize, flags: i32) -> i32 {
        return c::_open_osfhandle(handle, flags)
    }

    /// Makes CRT fd `to` a copy of `from` (its own duplicated OS handle).
    pub inline fn dup2(from: i32, to: i32) -> i32 {
        return c::_dup2(from, to)
    }

    pub inline fn close(fd: i32) -> i32 {
        return c::_close(fd)
    }

    /// CRT exit: atexit handlers, stream flush, then ExitProcess(status).
    pub inline fn exit(status: i32) -> ! {
        c::exit(status)
    }
}
