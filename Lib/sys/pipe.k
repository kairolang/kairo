/// --- The Kairo Project ----------------------------- Lib/sys/pipe.k --- ///
///
///   sys::pipe: an anonymous one-way byte channel. Neither end is inherited
///   by a program the process starts later.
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
import module::handle::Handle
import module::handle::RawHandle

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
}

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
}

eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as bsd_libc
}

eval if defined!(__NetBSD__) {
    import os::netbsd::libc as bsd_libc
}

eval if backend!(wasip2, wasi, uefi, legacy16, legacy, freestanding) {
    import module::standin::pipe as standin_pipe
}

eval if defined!(_WIN32) {
    import builtin::ctypes::c_wchar
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as winbase
    import os::windows::winerror_error as winerror
    import os::windows::winnt_misc as winnt
}

/// Both ends of a pipe. Each end is a `Handle` and moves out on its own.
pub class Pipe {
    /// The end that reads what the other end wrote.
    pub var read: Handle
    /// The end that writes what the other end reads.
    pub var write: Handle

    prot fn Pipe(self, @move r: Handle, @move w: Handle) {
        self.read  = r
        self.write = w
    }

    /// Takes both ends from `other`, which is left empty.
    @move
    pub fn Pipe(self, other: Self) {
        self.read  = other.read
        self.write = other.write
    }
}

/// Makes a pipe. With `overlapped` both ends are opened for `sys::poll`:
/// non-blocking on Linux, macOS and the BSDs, overlapped on Windows. On WASI,
/// which has no call that makes a pipe, and with no OS (UEFI, legacy BIOS,
/// freestanding) the pipe joins two handles of this program through a ring
/// buffer of 4096 bytes, and neither end ever waits: a read of an empty
/// pipe whose write end is open, or a write to a full one, raises the
/// would-block `IoError` whatever `overlapped` says.
//@ posix, windows: hand
//@ else: hand
pub fn create(overlapped: bool) panic(SpawnError!) -> Pipe

// --- by hand ----------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn create_posix(overlapped: bool) panic(SpawnError!) -> Pipe {
        var fds:  [i32; 2] = [-1, -1]
        var flags          = posix_fcntl::O_CLOEXEC
        if overlapped {
            flags = flags | posix_fcntl::O_NONBLOCK
        }

        eval if defined!(__linux__) {
            const r = unsafe linux_sys::pipe2(unsafe &fds[0], flags)
            if (r as usize) >= cold::ERR_MIN {
                cold::spawn_neg(r)
            }
        } else if defined!(__FreeBSD__) || defined!(__NetBSD__) {
            if unsafe bsd_libc::pipe2(unsafe &fds[0], flags) == -1 {
                cold::spawn_errno()
            }
        } else {
            // macOS has no pipe2: the flags are set after the pipe exists, so a
            // program started on another thread in between inherits both ends
            if unsafe posix_libc::pipe(unsafe &fds[0]) == -1 {
                cold::spawn_errno()
            }

            for var i: usize = 0; i < 2; ++i {
                posix_libc::fcntl(
                    fds[i],
                    posix_fcntl::F_SETFD,
                    posix_fcntl::FD_CLOEXEC,
                )

                if overlapped {
                    posix_libc::fcntl(
                        fds[i],
                        posix_fcntl::F_SETFL,
                        posix_fcntl::O_NONBLOCK,
                    )
                }
            }
        }

        return Pipe(
            unsafe Handle::adopt(RawHandle { value: fds[0] as isize }),
            unsafe Handle::adopt(RawHandle { value: fds[1] as isize }),
        )
    }
}

eval if defined!(_WIN32) {
    // makes each pipe name of this process its own
    priv static serial: u32 = 0

    // Appends `v` in hexadecimal at `at`; returns the index after it.
    priv fn put_hex(@inout name: [u16;], at: usize, v: u32) -> usize {
        var i = at
        for var shift: i32 = 28; shift >= 0; shift -= 4 {
            const d = ((v >> shift as u32) & 0xF) as u16
            name[i] = if d < 10 => 0x30 + d else => 0x57 + d
            ++i
        }

        return i
    }

    // An anonymous Windows pipe (CreatePipe) cannot be overlapped, so an
    // overlapped one is a named pipe with a name no one else can guess or
    // reopen: one instance, local clients only.
    priv fn create_windows(overlapped: bool) panic(SpawnError!) -> Pipe {
        if !overlapped {
            var r: win_types::HANDLE = &null
            var w: win_types::HANDLE = &null
            if unsafe win::CreatePipe(unsafe &r, unsafe &w, &null, 65536) == 0 {
                cold::spawn_bool()
            }

            return Pipe(
                unsafe Handle::adopt(
                    RawHandle { value: unsafe (r as usize) as isize },
                ),
                unsafe Handle::adopt(
                    RawHandle { value: unsafe (w as usize) as isize },
                ),
            )
        }

        var   storage: [u16; 40]
        var   name:    [u16;]    = storage[0..40]
        const prefix             = b"\\\\.\\pipe\\kairo-"
        var   n:       usize     = 0
        while n < prefix.size() {
            name[n] = prefix[n]
            ++n
        }

        loop {
            serial += 1
            var end = put_hex(&name, n, win::GetCurrentProcessId())
            name[end] = 0x2D
            end       = put_hex(&name, end + 1, serial)
            name[end] = 0
            const unsafe *wname = unsafe (&name[0] as unsafe *const u16 as unsafe *const c_wchar)
            const unsafe *r = unsafe win::CreateNamedPipeW(
                wname,
                winbase::PIPE_ACCESS_INBOUND | winbase::FILE_FLAG_FIRST_PIPE_INSTANCE | winbase::FILE_FLAG_OVERLAPPED,
                winbase::PIPE_TYPE_BYTE | winbase::PIPE_REJECT_REMOTE_CLIENTS,
                1,
                65536,
                65536,
                0,
                &null,
            )

            if r == win::invalid_handle_value() {
                const code = cold::win_code()
                // the name is taken: try the next one
                if code == winerror::ERROR_ACCESS_DENIED as i32
                    || code == winerror::ERROR_PIPE_BUSY as i32 {
                    continue
                }

                cold::fail_spawn(code)
            }

            const unsafe *w = unsafe win::CreateFileW(
                wname,
                winnt::GENERIC_WRITE,
                0,
                &null,
                win_misc::OPEN_EXISTING,
                winbase::FILE_FLAG_OVERLAPPED,
                &null,
            )

            if w == win::invalid_handle_value() {
                const code = cold::win_code()
                unsafe win::CloseHandle(r)
                cold::fail_spawn(code)
            }

            return Pipe(
                unsafe Handle::adopt(
                    RawHandle { value: unsafe (r as usize) as isize },
                ),
                unsafe Handle::adopt(
                    RawHandle { value: unsafe (w as usize) as isize },
                ),
            )
        }
    }
}

eval if backend!(wasip2, wasi, uefi, legacy16, legacy, freestanding) {
    priv fn create_else(overlapped: bool) panic(SpawnError!) -> Pipe {
        const r = standin_pipe::pipe_new()
        if r == 0 {
            panic OutOfMemory { code: 0 }
        }

        return Pipe(
            unsafe Handle::adopt(RawHandle { value: r }),
            unsafe Handle::adopt(RawHandle { value: r | 2 }),
        )
    }
}
