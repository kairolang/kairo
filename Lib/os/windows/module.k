/// --- The Kairo Project -------------------- Lib/os/windows/module.k --- ///
///
///   os::windows: the raw Windows layer, for both SDKs (the Windows
///   SDK with the MS CRT, and mingw-w64 with the UCRT). `sys` is the Win32,
///   NT and Winsock API; `crt` the few C runtime calls that must go through
///   the CRT. Both re-export the constants and types they take.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(_WIN32) {
    /// The constants `sys` takes, typed as their C parameters.
    priv import self::consts
    pub import self::consts::*
    /// The Win32, NT and Winsock API: what the OS returns, errors in
    /// GetLastError / WSAGetLastError.
    priv import self::sys
    pub import self::sys::*
    /// The C types `sys` takes, as aliases under their SDK names.
    priv import self::types
    pub import self::types::*
}
