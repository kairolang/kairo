/// --- The Kairo Project ------------------------------ Lib/sys/env.k --- ///
///
///   sys::env: the environment variables of the process. A target with no
///   OS has none, so every lookup there is null.
///
///   Every function here takes one lock: the C library's environment has
///   none, and a value read while another thread changes the environment
///   can be freed under the reader. C code in the same process that reads
///   or changes the environment without sys does not take it.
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
import module::os_str::*
import module::sync

eval if defined!(__wasi__) {
    import os::wasi::api as wasi
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
}

eval if defined!(_WIN32) {
    import builtin::ctypes::c_wchar
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winerror_error as win_winerror
}

/// The value of environment variable `name`, or null when it is not set.
/// A variable set to nothing gives an empty string. The value is a copy:
/// a later change to the environment does not reach it.
pub fn get(name: OsStr) -> OsString? {
    var held = EnvLock()
    return read(name)
}

// get's lookup; the caller holds the lock
//@ posix:   getenv(name)
//@ windows: hand
//@ wasi:    hand
//@ else:    => null
//@ on any => crash
priv fn read(name: OsStr) -> OsString?

// --- by hand ----------------------------------------------------------------

// The environment lock's word (sync's lock).
priv static env_word: u32 = 0

// Holds the environment lock from its making to its end. sys::process holds
// it while a child is made from the environment.
prot class EnvLock {
    pub fn EnvLock(self) {
        sync::lock(&env_word)
    }

    @copy fn EnvLock(self, const other: Self) = delete

    pub fn op finally(self) {
        sync::unlock(&env_word)
    }
}

eval if backend!(linux, darwin, freebsd, netbsd, windows) {
    /// Sets environment variable `name` to `value`, or removes it when
    /// `value` is null. Unsafe: C code in the same process may hold a value
    /// it read from the environment without this module's lock, and setting
    /// the variable can free it.
    pub fn set(name: OsStr, value: OsStr?) unsafe panic(SpawnError!) {
        var held = EnvLock()
        eval if defined!(_WIN32) {
            var n = WPath(name, true)
            if n.invalid() {
                cold::fail_spawn(cold::path_error(n.nul()))
            }

            if value == null {
                if unsafe win::SetEnvironmentVariableW(unsafe n.c_ptr(), &null) == 0 {
                    cold::spawn_bool()
                }

                return
            }

            var v = WPath(value, true)
            if v.invalid() {
                cold::fail_spawn(cold::path_error(v.nul()))
            }

            if unsafe win::SetEnvironmentVariableW(
                unsafe n.c_ptr(),
                unsafe v.c_ptr(),
            ) == 0 {
                cold::spawn_bool()
            }
        } else {
            var n = CPath(name)
            if n.invalid() {
                cold::fail_spawn(cold::invalid_input())
            }

            if value == null {
                if unsafe posix_libc::unsetenv(unsafe n.c_ptr()) == -1 {
                    cold::spawn_errno()
                }

                return
            }

            var v = CPath(value)
            if v.invalid() {
                cold::fail_spawn(cold::invalid_input())
            }

            if unsafe posix_libc::setenv(unsafe n.c_ptr(), unsafe v.c_ptr(), 1) == -1 {
                cold::spawn_errno()
            }
        }
    }
} else {
    /// Not on WASI, whose environment is the host's copy, nor with no OS.
    @unavailable("WASI's environment is the host's copy, and a target with no OS has none")
    pub fn set(name: OsStr, value: OsStr?) unsafe panic(SpawnError!) {
        crash!("sys::env: set on a target that has no such function")
    }
}

eval if defined!(_WIN32) {
    // A name is text, not a path: WPath(name) alone would make it absolute.
    priv fn read_windows(name: OsStr) -> OsString? {
        var n = WPath(name, true)
        if n.invalid() {
            return null
        }

        var buf_s:   [u16; 260]
        var buf_h:   [u16]
        var buf_p:   unsafe *u16 = unsafe &buf_s[0]
        var buf_cap: usize       = 260
        loop {
            unsafe win::SetLastError(0)
            const r = unsafe win::GetEnvironmentVariableW(unsafe n.c_ptr(), unsafe (buf_p as unsafe *c_wchar), (buf_cap as win_types::DWORD))
            if r == 0 {
                // zero with no error is a variable set to nothing
                const code = cold::win_code()
                if code == 0 {
                    return OsString::from_wide(buf_s[0..0])
                }

                if code == win_winerror::ERROR_ENVVAR_NOT_FOUND as i32 {
                    return null
                }

                crash!(f"env::read: GetEnvironmentVariableW failed ({code})")
            }

            if (r as usize) < buf_cap {
                if buf_cap == 260 {
                    return OsString::from_wide(buf_s[0..(r as usize)])
                }

                return OsString::from_wide(buf_h[0..(r as usize)])
            }

            buf_cap = (r as usize) + 1
            buf_h   = [u16]::with_size(buf_cap)
            buf_p   = unsafe &buf_h[0]
        }
    }
}

eval if defined!(__wasi__) {
    // WASI hands the whole block over at once: NAME=value strings, each
    // ended by a zero byte.
    priv fn read_wasi(name: OsStr) -> OsString? {
        var count: u32 = 0
        var size:  u32 = 0
        if unsafe wasi::environ_sizes_get(unsafe &count, unsafe &size) != 0 || count == 0 {
            return null
        }

        var ptrs  = [usize]::with_size(count as usize)
        var block = [u8]::with_size(size as usize)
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
