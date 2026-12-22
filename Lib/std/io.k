/// --- The Kairo Project --------------------------------- Lib/std/io.k --- ///
///
///   Unbuffered, length-delimited writes to stdout and stderr: `print`,
///   `println`, `eprint`, `eprintln`, and `flush` for C stdio output.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

// A target with an OS and a C library writes through write(2) (write.h). UEFI and BIOS have none,
// so they write through sys's console. Freestanding has no console to write to: its io functions
// are @unavailable. The tiers are sys's TIERS table. The ffi import is unconditional, and write.h
// declares nothing where there is no C library: a guarded ffi import keeps its spelling in the
// headers --emit-headers writes, an unguarded one is written as a path a consumer can find.
priv eval HOSTED: bool = defined!(__unix__) || defined!(_WIN32) || defined!(__APPLE__) || defined!(__wasi__)
priv eval SYS_CONSOLE: bool = !HOSTED && (defined!(__UEFI__) || defined!(__kairo_env_code16__)
    || defined!(__i386__) || defined!(__x86_64__))
priv eval FREESTANDING: bool = !HOSTED && !SYS_CONSOLE

ffi "c" import "write.h" // unistd.h, or io.h on Windows; stdio.h for flush

// console.k holds the sys import: a file with an ffi import has its eval-if imports followed on
// every target, taken or not, and sys::handle would come into every program that prints. On a
// target that does not write through sys, console.k's write is @unavailable.
import module::console
import string::*

eval if FREESTANDING {
    @unavailable("std::io does not exist on freestanding: a bare machine has no console, so the program has no standard output")
    pub fn println(const s: string)

    @unavailable("std::io does not exist on freestanding: a bare machine has no console, so the program has no standard output")
    pub fn print(const s: string)

    @unavailable("std::io does not exist on freestanding: a bare machine has no console, so the program has no standard error")
    pub fn eprintln(const s: string)

    @unavailable("std::io does not exist on freestanding: a bare machine has no console, so the program has no standard error")
    pub fn eprint(const s: string)

    @unavailable("std::io does not exist on freestanding: a bare machine has no console, so there is no C stdio to flush")
    pub fn flush()
} else {
    /// Writes `s` followed by a newline to standard output.
    ///
    /// Unbuffered: the bytes are out when the call returns. A line shorter than 4096 bytes goes
    /// out in a single `write(2)`, so concurrent lines from different threads are not split.
    /// Longer lines take two writes (the text, then the newline). Write errors are ignored.
    ///
    /// ### Parameters
    /// - `s`: the text to write
    ///   \example
    ///   ```kairo
    ///   import std::io
    ///
    /// fn main() -> i32 {
    ///     io::println("hello")
    ///     return 0
    /// }
    /// ```
    pub fn println(const s: string) {
        write_line_(1, s)
    }

    /// Writes `s` to standard output without a trailing newline.
    ///
    /// Unbuffered, like `println`. Write errors are ignored.
    ///
    /// ### Parameters
    /// - `s`: the text to write
    pub fn print(const s: string) {
        write_all_(1, s.bytes())
    }

    /// Writes `s` followed by a newline to standard error.
    ///
    /// Same single-write behaviour as `println`. Because neither stream is buffered, output to
    /// stdout and stderr interleaves in call order when both go to the same place (`2>&1`).
    ///
    /// ### Parameters
    /// - `s`: the text to write
    pub fn eprintln(const s: string) {
        write_line_(2, s)
    }

    /// Writes `s` to standard error without a trailing newline.
    ///
    /// ### Parameters
    /// - `s`: the text to write
    pub fn eprint(const s: string) {
        write_all_(2, s.bytes())
    }

    /// Flushes the C runtime's stdio buffers on every stream.
    ///
    /// Nothing in `std::io` buffers, so this exists only for ordering against C and C++ code that
    /// writes through stdio (`printf`, `fwrite(stdout)`, a C++ library). stdout is block-buffered
    /// when it is a pipe or a file, so bytes such code wrote before a print here can otherwise
    /// appear after it. Call `flush` at that boundary. A target with no C library has no buffers to
    /// flush and the call does nothing.
    pub fn flush() {
        eval if HOSTED {
            unsafe {
                kstd_flush_stdio()
            }
        }
    }

    /// One write for the line and its newline when it fits a stack page, so a
    /// line from one thread is never split by another's (and a reader of a pipe
    /// sees whole lines); a longer one is two writes.
    priv fn write_line_(fd: i32, const s: string) {
        const n = s.size()
        if n < 4096 {
            var buf: [u8; 4096] // never initialized; only the bytes written are read
            for var i: usize = 0; i < n; ++i {
                buf[i] = s.data()[i]
            }

            buf[n] = 10
            write_all_(fd, buf[0..n + 1])
            return
        }

        write_all_(fd, s.bytes())
        write_all_(fd, "\n".bytes())
    }

    /// A write is short on pipes and sockets; loop until every byte is out. An error ends it, and
    /// so does a write that took nothing, or the loop never terminates. This function will be able to
    /// crash! later.
    priv fn write_all_(fd: i32, bytes: [const u8;]) {
        var off: usize = 0
        while off < bytes.size() {
            var w: usize = 0
            eval if SYS_CONSOLE {
                w = console::write(fd, bytes[off..])
            } else {
                // capped per chunk at 0x7FFFF000: Linux clamps there anyway (MAX_RW_COUNT), and
                // msvcrt's write takes unsigned int and returns int. A negative return is an
                // error; errno is a macro and cannot be imported, so EINTR is indistinguishable.
                var chunk: usize = bytes.size() - off
                if chunk > 0x7FFFF000 {
                    chunk = 0x7FFFF000
                }

                unsafe {
                    const r = write(fd, unsafe &bytes[off], chunk as u32)
                    if r > 0 {
                        w = r as usize
                    }
                }
            }

            if w == 0 {
                return
            }

            off += w
        }
    }
}
