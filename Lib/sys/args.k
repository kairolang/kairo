/// --- The Kairo Project ----------------------------- Lib/sys/args.k --- ///
///
///   sys::args: the arguments the program was started with, the program's
///   own name first. They are read from the OS on first use and kept for the
///   life of the process, so a library with no `main` of its own sees them
///   too. A target with no OS has none.
///
///   On Linux, macOS, the BSDs and WASI an argument is the bytes it was
///   given. On Windows the OS hands over one command line, split here by
///   the rules the C runtime uses.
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

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::posix::fcntl as posix_fcntl
}

eval if defined!(__APPLE__) {
    import os::darwin::libc as darwin_libc
}

eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as bsd_libc
    import os::freebsd::sysctl as bsd_sysctl
    import os::posix::libc as posix_libc
}

eval if defined!(__NetBSD__) {
    import os::netbsd::libc as bsd_libc
    import os::netbsd::sysctl as bsd_sysctl
    import os::posix::libc as posix_libc
}

eval if defined!(_WIN32) {
    import os::windows::sys as win
}

eval if defined!(__wasi__) {
    import os::wasi::api as wasi
}

priv static loaded: bool       = false
priv static list:   [OsString]

// Read once; a second thread that arrives during the first read would read
// too, so the entry code of a program reads before it starts any thread.
priv fn ensure() {
    @unlikely
    if !loaded {
        var found: [OsString]
        load(&found)
        list   = found
        loaded = true
    }
}

/// The number of arguments, the program's name included.
pub fn count() -> usize {
    ensure()
    return list.size()
}

/// Argument `i`, where 0 is the program's name; null past the last. The
/// view is valid for the life of the process.
pub fn get(i: usize) -> OsStr? {
    ensure()
    if i >= list.size() {
        return null
    }

    return list[i].as_os_str()
}

// Appends the arguments the OS has for this process.
//@ linux, darwin, freebsd, netbsd, windows, wasi: hand
//@ else: nop
prot fn load(@inout out: [OsString])

// --- by hand ----------------------------------------------------------------

// Appends each zero-terminated string of `block`.
priv fn split_nul(block: [const u8;], @inout out: [OsString]) {
    var at: usize = 0
    while at < block.size() {
        var end = at
        while end < block.size() && block[end] != 0 {
            ++end
        }

        out.push(OsString::from_bytes(block[at..end]))
        at = end + 1
    }
}

eval if defined!(__linux__) {
    // The kernel keeps the argument block readable at /proc/self/cmdline. A C
    // library's own copy is reachable only from its entry code, which a
    // library with no main does not have.
    priv fn load_linux(@inout out: [OsString]) {
        const fd = unsafe linux_sys::openat(
            posix_fcntl::AT_FDCWD,
            "/proc/self/cmdline".c_str(),
            posix_fcntl::O_RDONLY | posix_fcntl::O_CLOEXEC,
            0,
        )

        if (fd as usize) >= cold::ERR_MIN {
            return
        }

        var block: [u8]
        var piece: [u8; 4096]
        loop {
            const n = unsafe linux_sys::read(fd as i32, unsafe &piece[0], 4096)
            if (n as usize) >= cold::ERR_MIN {
                if cold::interrupted_neg(n) {
                    continue
                }

                break
            }

            if n == 0 {
                break
            }

            for var i: usize = 0; i < n as usize; ++i {
                block.push(piece[i])
            }
        }

        unsafe linux_sys::close(fd as i32)
        split_nul(block, &out)
    }
}

eval if defined!(__APPLE__) {
    priv fn load_darwin(@inout out: [OsString]) {
        const        n   = darwin_libc::ns_get_argc()
        const unsafe **v = darwin_libc::ns_get_argv()
        for var i: i32 = 0; i < n; ++i {
            out.push(unsafe OsString::from_c(unsafe *(v + i as usize)))
        }
    }
}

eval if defined!(__FreeBSD__) || defined!(__NetBSD__) {
    // The kernel returns the arguments as one block of zero-terminated strings.
    priv fn load_block(mib: [const i32;], @inout out: [OsString]) {
        var size: usize = 0
        if unsafe bsd_libc::sysctl(
            unsafe &mib[0],
            mib.size() as u32,
            &null,
            unsafe &size,
            &null,
            0,
        ) != 0
            || size == 0 {
            return
        }

        var block = [u8]::with_len(size)
        if unsafe bsd_libc::sysctl(
            unsafe &mib[0],
            mib.size() as u32,
            unsafe (&block[0] as unsafe *void),
            unsafe &size,
            &null,
            0,
        ) != 0 {
            return
        }

        var view: [const u8;] = block
        split_nul(view[0..size], &out)
    }
}

eval if defined!(__FreeBSD__) {
    priv fn load_freebsd(@inout out: [OsString]) {
        var mib: [i32; 4] = [
            bsd_sysctl::CTL_KERN,
            bsd_sysctl::KERN_PROC,
            bsd_sysctl::KERN_PROC_ARGS,
            -1,
        ]

        load_block(mib[0..4], &out)
    }
}

eval if defined!(__NetBSD__) {
    priv fn load_netbsd(@inout out: [OsString]) {
        var mib: [i32; 4] = [
            bsd_sysctl::CTL_KERN,
            bsd_sysctl::KERN_PROC_ARGS,
            posix_libc::getpid(),
            bsd_sysctl::KERN_PROC_ARGV,
        ]

        load_block(mib[0..4], &out)
    }
}

eval if defined!(__wasi__) {
    priv fn load_wasi(@inout out: [OsString]) {
        var count: u32 = 0
        var size:  u32 = 0
        if unsafe wasi::args_sizes_get(unsafe &count, unsafe &size) != 0 || count == 0 {
            return
        }

        var ptrs  = [usize]::with_len(count as usize)
        var block = [u8]::with_len(size as usize)
        if unsafe wasi::args_get(
            unsafe (&ptrs[0] as unsafe *void as unsafe *unsafe *u8),
            unsafe &block[0],
        ) != 0 {
            return
        }

        split_nul(block, &out)
    }
}

eval if defined!(_WIN32) {
    // Splits the command line as the C runtime does. The program's name ends
    // at the next quote when it starts with one, else at the first blank, and
    // has no escapes. In every other argument a quote starts or ends a quoted
    // part, two quotes inside a quoted part are one quote, and backslashes are
    // themselves unless a quote follows: then each pair is one backslash and an
    // odd one makes the quote a plain character.
    priv fn load_windows(@inout out: [OsString]) {
        const unsafe *line       = unsafe (win::GetCommandLineW() as unsafe *const u16)
        var          i:    usize = 0
        var          arg:  [u16]
        unsafe {
            if *line == 0 {
                return
            }

            if *line == 0x22 {
                ++i
                while *(line + i) != 0 && *(line + i) != 0x22 {
                    arg.push(*(line + i))
                    ++i
                }

                if *(line + i) == 0x22 {
                    ++i
                }
            } else {
                while *(line + i) != 0 && *(line + i) != 0x20 && *(line + i) != 0x09 {
                    arg.push(*(line + i))
                    ++i
                }
            }

            out.push(OsString::from_wide(arg))
            loop {
                while *(line + i) == 0x20 || *(line + i) == 0x09 {
                    ++i
                }

                if *(line + i) == 0 {
                    break
                }

                arg.clear()
                var quoted = false
                loop {
                    var c = *(line + i)
                    if c == 0 || (!quoted && (c == 0x20 || c == 0x09)) {
                        break
                    }

                    var slashes: usize = 0
                    while c == 0x5C {
                        ++slashes
                        ++i
                        c = *(line + i)
                    }

                    if c == 0x22 {
                        for var k: usize = 0; k < slashes / 2; ++k {
                            arg.push(0x5C)
                        }

                        if slashes % 2 == 1 {
                            arg.push(0x22)
                        } else if quoted && *(line + i + 1) == 0x22 {
                            arg.push(0x22)
                            ++i
                        } else {
                            quoted = !quoted
                        }

                        ++i
                    } else {
                        for var k: usize = 0; k < slashes; ++k {
                            arg.push(0x5C)
                        }

                        if c != 0 && (quoted || (c != 0x20 && c != 0x09)) {
                            arg.push(c)
                            ++i
                        }
                    }
                }

                out.push(OsString::from_wide(arg))
            }
        }
    }
}
