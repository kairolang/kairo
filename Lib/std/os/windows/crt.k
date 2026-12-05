/// --- The Kairo Project ----------------------- Lib/std/os/windows/crt.k --- ///
///
///   The C runtime calls std::os::windows binds, kept apart from the Win32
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
    ffi "c++" import "../include/kos/windows.hh" as c

    /// The CRT's errno of the calling thread (not GetLastError).
    pub inline fn err() -> i32 {
        return c::kos::err()
    }

    pub inline fn set_err(e: i32) {
        c::kos::set_err(e)
    }

    /// CRT exit: atexit handlers, stream flush, then ExitProcess(status).
    pub inline fn exit(status: i32) -> ! {
        c::exit(status)
    }
}
