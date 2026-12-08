/// --- The Kairo Project ------------------------------ Lib/sys/env.k --- ///
///
///   sys::env: the environment variables of the process. A target with no
///   OS has none, so every lookup there is null.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::os_str::*

eval if defined!(__wasi__) {
    import os::wasi::api as wasi
}

/// The value of environment variable `name`, or null when it is not set.
/// A variable set to nothing gives an empty string. The value is a copy:
/// a later change to the environment does not reach it.
//@ posix:   getenv(name)
//@ windows: GetEnvironmentVariableW(name, out buf[], cap); on ERROR_ENVVAR_NOT_FOUND => null
//@ wasi:    hand
//@ else:    => null
//@ on any => crash
pub fn get(name: OsStr) -> OsString?

// --- by hand ----------------------------------------------------------------

eval if defined!(__wasi__) {
    // WASI hands the whole block over at once: NAME=value strings, each
    // ended by a zero byte.
    priv fn get_wasi(name: OsStr) -> OsString? {
        var count: u32 = 0
        var size:  u32 = 0
        if unsafe wasi::environ_sizes_get(unsafe &count, unsafe &size) != 0 || count == 0 {
            return null
        }

        var ptrs  = [usize]::with_len(count as usize)
        var block = [u8]::with_len(size as usize)
        if unsafe wasi::environ_get(
            unsafe (&ptrs[0] as unsafe *void as unsafe *unsafe *u8),
            unsafe &block[0],
        ) != 0 {
            return null
        }

        const want              = name.bytes()
        var   view: [const u8;] = block
        var   at:   usize       = 0
        while at < view.size() {
            var end = at
            while end < view.size() && view[end] != 0 {
                ++end
            }

            const entry = view[at..end]
            if entry.size() > want.size() && entry[want.size()] == 0x3D {
                var same = true
                for var i: usize = 0; i < want.size(); ++i {
                    if entry[i] != want[i] {
                        same = false
                    }
                }

                if same {
                    return OsString::from_bytes(
                        entry[(want.size() + 1)..entry.size()],
                    )
                }
            }

            at = end + 1
        }

        return null
    }
}
