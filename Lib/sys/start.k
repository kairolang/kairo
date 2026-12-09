/// --- The Kairo Project ---------------------------- Lib/sys/start.k --- ///
///
///   sys::start: the setup that runs before main in every program that uses
///   sys's handles (sys::handle imports it). Written by hand.
///
///   On Linux, macOS and the BSDs a standard descriptor (0, 1 or 2) the
///   program was started without is opened on /dev/null, so a later open
///   cannot get its number and take output meant for it; SIGPIPE is
///   ignored, so a write to a closed pipe raises BrokenPipe instead of
///   ending the program. On Windows a standard handle whose value names
///   nothing is set to NUL for the same reason; a null one is left null,
///   since no open can return null and a write to it drops the bytes
///   (handle::write). WASI's host owns descriptors 0 to 2 and numbers every
///   open itself, and a target with no OS has only the console stand-in:
///   there is nothing to do on either.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}

eval if defined!(__linux__) {
    import os::linux::libc as linux_libc
}

eval if defined!(_WIN32) {
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as win_base
    import os::windows::winerror_error as winerror
    import os::windows::winnt_misc as winnt
    import module::os_str::*
}

eval if backend!(windows) {
    import os::windows_crt::crt as win_crt
}

// 102, the first library slot: after the runtime's 101 (the argument record,
// the crash handler) and before sys's once values (300), the libraries'
// other globals (400) and the program's (401 and up), so nothing opens a
// descriptor before the standard ones are held. Only where there is
// something to do: WASI and the no-OS tiers get no constructor at all.
eval if backend!(linux, darwin, freebsd, netbsd, windows) {
    @init_priority(102)
    static started: bool = setup()

    priv fn setup() -> bool {
        eval if backend!(linux, darwin, freebsd, netbsd) {
            unsafe sig_install(
                posix_misc::SIGPIPE,
                posix_libc::sig_ign(),
                0,
                &null,
            )

            for var fd: i32 = 0; fd < 3; ++fd {
                if posix_libc::fcntl(fd, posix_fcntl::F_GETFD, 0) != -1
                    || cold::libc_code() != posix_errno::EBADF {
                    continue
                }

                // inherited by design, so no O_CLOEXEC; open takes the lowest free
                // number, which is fd since every one below it is open by now
                if null_fd(0) != fd {
                    // running on with fd closed would let a later open take it
                    // (fd 1: the program's output goes into that file)
                    cannot_open_null()
                }
            }
        } else if backend!(windows) {
            const ids: [u32; 3] = [
                win_base::STD_INPUT_HANDLE,
                win_base::STD_OUTPUT_HANDLE,
                win_base::STD_ERROR_HANDLE,
            ]

            for var i: usize = 0; i < 3; ++i {
                const unsafe *h = win::GetStdHandle(ids[i])
                if h == &null || h == win::invalid_handle_value() {
                    continue
                }

                // FILE_TYPE_UNKNOWN with NO_ERROR is a real handle of no known
                // type; cleared first so an older error cannot pass for one
                win::SetLastError(0)
                if win::GetFileType(h) != win_base::FILE_TYPE_UNKNOWN
                    || win::GetLastError() != winerror::ERROR_INVALID_HANDLE {
                    continue
                }

                const unsafe *n = null_handle(false)
                if n == win::invalid_handle_value() || win::SetStdHandle(ids[i], n) == 0 {
                    crash!("sys: cannot open NUL for a standard handle that is not open")
                }

                crt_rebind(i as i32, h)
            }
        }

        return true
    }
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    // The crash handler reports on fd 2; when that is the closed one, the
    // reason goes to fd 1 if it is open, else nowhere.
    priv fn cannot_open_null() {
        const why = b"sys: cannot open /dev/null for a closed standard descriptor\n"
        if posix_libc::fcntl(2, posix_fcntl::F_GETFD, 0) == -1
            && posix_libc::fcntl(1, posix_fcntl::F_GETFD, 0) != -1 {
            unsafe posix_libc::write(
                1,
                why.data() as unsafe *const void,
                why.size(),
            )
        }

        crash!("sys: cannot open /dev/null for a closed standard descriptor")
    }

    /// /dev/null opened read-write with `flags` added, retried while
    /// interrupted; -1 with errno set when it cannot be opened.
    prot fn null_fd(flags: i32) -> i32 {
        loop {
            const fd = unsafe posix_libc::openat(
                posix_fcntl::AT_FDCWD,
                "/dev/null".c_str(),
                posix_fcntl::O_RDWR | flags,
                0,
            )

            if fd != -1 || !cold::interrupted_errno() {
                return fd
            }
        }
    }

    /// sigaction with `handler` and `flags` and an empty mask, the old
    /// action into `old` (may be null).
    prot fn sig_install(n:       i32,
                        handler: posix_types::SigHandler,
                        flags:   i32,
                        old:     unsafe *posix_types::Sigaction) unsafe -> i32 {
        var act: posix_types::Sigaction
        posix_libc::sigemptyset(unsafe &act.sa_mask)
        act.sa_flags = flags
        eval if defined!(__linux__) {
            linux_libc::sigaction_set_handler(unsafe &act, handler)
        } else {
            posix_libc::sigaction_set_handler(unsafe &act, handler)
        }

        return posix_libc::sigaction(n, unsafe &act, old)
    }
}

eval if defined!(_WIN32) {
    /// NUL opened for reading and writing, inheritable when `inherit`;
    /// INVALID_HANDLE_VALUE with the reason in GetLastError on failure.
    prot fn null_handle(inherit: bool) -> win_types::HANDLE {
        var sa: win_types::SECURITY_ATTRIBUTES
        sa.nLength        = sizeof win_types::SECURITY_ATTRIBUTES as u32
        sa.bInheritHandle = 0
        if inherit {
            sa.bInheritHandle = 1
        }

        var nul = WPath(OsStr::of("NUL"), true)
        return unsafe win::CreateFileW(
            unsafe nul.c_ptr(),
            winnt::GENERIC_READ | winnt::GENERIC_WRITE,
            3,
            unsafe &sa,
            win_misc::OPEN_EXISTING,
            0,
            &null,
        )
    }

    // SetStdHandle leaves the C runtime's fd table alone, so C stdio in this
    // program would keep writing through `stale`, a value a later open can
    // be handed. Invariant: after start, CRT fd `fd` never holds `stale`;
    // it holds a NUL handle of its own when it held `stale` or nothing.
    priv fn crt_rebind(fd: i32, stale: win_types::HANDLE) {
        const now = win_crt::get_osfhandle(fd)
        if now != -1 && now != -2 && now != unsafe (stale as usize) as isize {
            return
        }

        const unsafe *n = null_handle(false)
        if n == win::invalid_handle_value() {
            crash!("sys: cannot open NUL for a standard handle that is not open")
        }

        // the new fd owns n; _dup2 gives fd a handle of its own, then the
        // temporary goes with its handle
        const tmp = win_crt::open_osfhandle(unsafe (n as usize) as isize, 0)
        if tmp == -1 || win_crt::dup2(tmp, fd) != 0 {
            crash!("sys: cannot open NUL for a standard handle that is not open")
        }

        if tmp != fd {
            win_crt::close(tmp)
        }
    }
}
