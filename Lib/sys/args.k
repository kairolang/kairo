/// --- The Kairo Project ----------------------------- Lib/sys/args.k --- ///
///
///   sys::args: the arguments the program was started with, the program's
///   own name first, kept for the life of the process. A global initializer
///   may read them: on Linux, macOS and the BSDs they are the ones the
///   program's entry recorded before any initializer ran, and on Windows and
///   WASI the OS gives them at any time. A library loaded into a program that
///   is not Kairo's sees none on Linux, macOS and the BSDs.
///
///   On Linux, macOS, the BSDs and WASI an argument is the bytes it was
///   given. On Windows the OS hands over one command line, split here by
///   the rules the C runtime uses.
///
///   With no OS the start code reads them from the loader before the
///   program runs, and they are main's argv:
///
///   - UEFI: the UEFI Shell's arguments, else the image's LoadOptions as
///     UTF-16, split as the Shell splits a line. LoadOptions that is not
///     text gives no arguments. The bytes are WTF-8, as on Windows.
///   - x86 with no OS: the Multiboot or Multiboot2 command line, split as
///     GRUB writes it. A boot sector or a flat image has none.
///   - QEMU's virt boards: the device tree's /chosen/bootargs, split the
///     same way.
///
///   Argument 0 is the program's name. Where the loader gives none it is
///   the image's path on UEFI and empty elsewhere, so the first argument is
///   always number 1. At most 4096 bytes and 256 arguments are kept, and
///   only whole ones.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::ctypes::c_char
import os::arch::args as arch_args
import module::os_str::*

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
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
/// view is valid for the life of the process. An argument need not be UTF-8:
/// `os_str::to_string` gives its text as a `string`, or null.
///
/// \example
/// ```kairo
/// import std::io::println
/// import sys::args
/// import sys::os_str
///
/// fn main() {
///     // Argument 0 is the program's name.
///     for i in 1..args::count() {
///         var arg? = args::get(i)
///         if arg? {
///             var text = os_str::to_string(arg) ?? "(not UTF-8)"
///             println(f"{i}: {text}")
///         }
///     }
/// }
/// ```
pub fn get(i: usize) -> OsStr? {
    ensure()
    if i >= list.size() {
        return null
    }

    return list[i].as_os_str()
}

// Appends the arguments the OS or the loader has for this program.
//@ linux, darwin, freebsd, netbsd, windows, wasi: hand
//@ uefi, legacy, freestanding: => load_noos(&out)
prot fn load(@inout out: [OsString])

// --- by hand ----------------------------------------------------------------

// Appends each zero-terminated string of `block`.
priv fn split_nul(block: [const u8;], @inout out: [OsString]) {
    var at: usize = 0
    while at < block.size() {
        const end = at + nul_at(block[at..block.size()])

        out.push(OsString::from_bytes(block[at..end]))
        at = end + 1
    }
}

eval if backend!(linux, darwin, freebsd, netbsd, uefi, legacy16, legacy, freestanding) {
    // Appends the `n` C strings at `v`.
    priv fn load_vector(n: i32, v: unsafe *unsafe *c_char, @inout out: [OsString]) {
        for var i: i32 = 0; i < n; ++i {
            out.push(unsafe OsString::from_c(unsafe *(v + i as usize)))
        }
    }
}

eval if backend!(uefi, legacy16, legacy, freestanding) {
    priv fn load_noos(@inout out: [OsString]) {
        // wasm32 and other freestanding targets have no loader to ask
        eval if arch_args::PRESENT {
            load_vector(arch_args::count(), arch_args::vector(), &out)
        }
    }
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    // argv as the program's entry recorded it: its strings live as long as
    // the process.
    priv fn load_recorded(@inout out: [OsString]) {
        load_vector(
            posix_libc::start_arg_count(),
            posix_libc::start_arg_values(),
            &out,
        )
    }
}

eval if defined!(__linux__) {
    priv fn load_linux(@inout out: [OsString]) {
        load_recorded(&out)
    }
}

eval if defined!(__APPLE__) {
    priv fn load_darwin(@inout out: [OsString]) {
        load_recorded(&out)
    }
}

eval if defined!(__FreeBSD__) {
    priv fn load_freebsd(@inout out: [OsString]) {
        load_recorded(&out)
    }
}

eval if defined!(__NetBSD__) {
    priv fn load_netbsd(@inout out: [OsString]) {
        load_recorded(&out)
    }
}

eval if defined!(__wasi__) {
    priv fn load_wasi(@inout out: [OsString]) {
        var count: u32 = 0
        var size:  u32 = 0
        if unsafe wasi::args_sizes_get(unsafe &count, unsafe &size) != 0 || count == 0 {
            return
        }

        var ptrs  = [usize]::with_size(count as usize)
        var block = [u8]::with_size(size as usize)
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
