/// --- The Kairo Project --------------------------- Lib/sys/handle.k --- ///
///
///   sys::handle: an open OS object and the I/O every kind of handle has.
///   `RawHandle` is the OS's number for the object and owns nothing;
///   `Handle` owns one, moves and never copies, and closes it when dropped.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::error::*

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
}
eval if defined!(_WIN32) {
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winerror_error as winerror
    import os::windows::winbase as winbase
}
eval if defined!(__wasi__) {
    import os::wasi::api as wasi
    import os::wasi::wasip1 as wasip1
}
eval if backend!(uefi, legacy16, legacy, freestanding) {
    import module::standin::console as standin_console
    import module::standin::pipe as standin_pipe
}
eval if defined!(__UEFI__) {
    import os::uefi::image as efi_image
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}
import module::cold

/// The OS's number for an open object: a file descriptor, or the bits of a
/// Windows HANDLE. A plain value: copying it copies no ownership.
pub struct RawHandle {
    pub var value: isize
    //@ raw linux, posix, wasi: i32 = value as i32 <- RawHandle { value: r as isize }
    //@ raw linux: isize = value <- RawHandle { value: r }
    //@ raw windows: HANDLE = unsafe ((value as usize) as unsafe *void) <- RawHandle { value: unsafe (r as usize) as isize }
    //@ raw windows: SOCKET = value as SOCKET <- RawHandle { value: r as isize }
    //@ raw else: isize = value <- RawHandle { value: r }
}

/// Owns an open object. Moves, never copies; dropping it closes the object
/// and ignores what the OS says, so a caller that needs the answer calls
/// `close`.
pub class Handle {
    priv var _raw: RawHandle
    //@ raw linux, posix, wasi: i32 = Handle::release(self).value as i32 <- unsafe Handle::adopt(RawHandle { value: r as isize })
    //@ raw linux: isize = Handle::release(self).value <- unsafe Handle::adopt(RawHandle { value: r })
    //@ raw windows: HANDLE = unsafe ((Handle::release(self).value as usize) as unsafe *void) <- unsafe Handle::adopt(RawHandle { value: unsafe (r as usize) as isize })
    //@ raw else: isize = Handle::release(self).value <- unsafe Handle::adopt(RawHandle { value: r })

    priv inline fn Handle(self, raw: RawHandle) {
        self._raw = raw
    }

    @move
    pub inline fn Handle(self, other: Self) {
        self._raw = other._raw
        other._raw = RawHandle { value: -1 }
    }

    pub inline fn op finally(self) {
        if self._raw.value != -1 {
            try {
                close_raw(self._raw)
            } catch {
            }
        }
    }

    /// Takes ownership of `raw`. Unsafe: `raw` must be open and owned by
    /// nothing else.
    pub static inline fn adopt(raw: RawHandle) unsafe -> Handle {
        return Handle(raw)
    }

    /// The object's number, still owned by this handle.
    pub inline fn raw(const self) -> RawHandle {
        return self._raw
    }

    /// Gives up ownership without closing.
    pub static inline fn release(@move h: Handle) -> RawHandle {
        const r = h._raw
        h._raw = RawHandle { value: -1 }
        return r
    }
}

/// The standard input of the process. Borrowed: never close it through a `Handle`.
//@ windows: GetStdHandle(STD_INPUT_HANDLE)
//@ else:    => RawHandle { value: 0 }
pub fn stdin() -> RawHandle

/// The standard output of the process.
//@ windows: GetStdHandle(STD_OUTPUT_HANDLE)
//@ else:    => RawHandle { value: 1 }
pub fn stdout() -> RawHandle

/// The standard error output of the process.
//@ windows: GetStdHandle(STD_ERROR_HANDLE)
//@ else:    => RawHandle { value: 2 }
pub fn stderr() -> RawHandle

/// Reads up to `buf.size()` bytes into `buf` and returns how many; 0 at the
/// end of input. An interrupted read is repeated. On a target with no OS the
/// handle is a console slot and the bytes come from the installed console.
//@ posix:   read(h, buf)
//@ windows: ReadFile(h, buf, out, null); on ERROR_BROKEN_PIPE | ERROR_HANDLE_EOF => 0
//@ wasi:    hand
//@ else:    hand
pub inline fn read(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize

/// Writes up to `bytes.size()` bytes and returns how many were taken, which
/// may be fewer. An interrupted write is repeated. A standard handle that is
/// closed, or null as in a Windows program with no console, takes the bytes
/// and drops them: printing never stops a program.
//@ posix:   write(h, bytes); on EBADF => discarded(h, bytes)
//@ windows: WriteFile(h, bytes, out, null); on ERROR_INVALID_HANDLE => discarded(h, bytes)
//@ wasi:    hand
//@ else:    hand
pub inline fn write(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize

/// Reads at `offset` without moving the handle's position; 0 at the end.
/// Files only: a pipe or terminal raises `IoError` with kind `InvalidInput`.
/// With no OS a console slot or a pipe end has no offsets: the call reads
/// as `read` does.
//@ linux:   pread64(h, buf, offset as i64)
//@ posix:   pread(h, buf, offset as i64)
//@ windows, wasi, else: hand
pub inline fn read_at(h: RawHandle, @inout buf: [u8;], offset: u64) panic(FsError!) -> usize

/// Writes at `offset` without moving the handle's position. Files only.
/// With no OS a console slot or a pipe end writes as `write` does.
//@ linux:   pwrite64(h, bytes, offset as i64)
//@ posix:   pwrite(h, bytes, offset as i64)
//@ windows, wasi, else: hand
pub inline fn write_at(h: RawHandle, bytes: [const u8;], offset: u64) panic(FsError!) -> usize

/// Reads into the buffers of `bufs` in order, as one read where the OS has
/// one, and returns the bytes read; 0 at the end of input. At most the
/// first 16 buffers are used in one call.
//@ posix, windows, wasi, else: hand
pub fn read_v(h: RawHandle, bufs: [[u8;];]) panic(FsError!) -> usize

/// Writes the buffers of `bufs` in order, as one write where the OS has
/// one, and returns the bytes taken, which may be fewer than the total. At
/// most the first 16 buffers are used in one call.
//@ posix, windows, wasi, else: hand
pub fn write_v(h: RawHandle, bufs: [[const u8;];]) panic(FsError!) -> usize

/// Closes `h` and reports what the OS said. The handle is gone either way:
/// a close is never repeated.
//@ posix:   close(h)
//@ windows: CloseHandle(h)
//@ wasi:    fd_close(h)
//@ else:    hand
pub inline fn close(@move h: Handle) panic(FsError!)

/// Closes the object `h` names. For an owner that holds a `RawHandle`: it
/// raises what the OS said and never stops the program.
//@ posix:   close(h)
//@ windows: CloseHandle(h)
//@ wasi:    fd_close(h)
//@ else:    hand
//@ notrap
prot fn close_raw(h: RawHandle) panic(FsError!)

/// Whether a program this process starts later receives the handle. Every
/// handle sys opens starts as not inherited. Does nothing on a target that
/// starts no programs.
//@ posix:   libc::fcntl(h, F_SETFD, FD_CLOEXEC * (1 - on as i32))
//@ windows: SetHandleInformation(h, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT * (on as u32))
//@ else:    nop
pub fn set_inheritable(h: RawHandle, on: bool) panic(SpawnError!)

// --- by hand ----------------------------------------------------------------

// What a write to a handle that is not open answers: every byte taken for a
// standard handle (fds 0 to 2; on Windows the null and invalid values
// GetStdHandle gives a program with no console), else the misuse trap.
priv fn discarded(h: RawHandle, bytes: [const u8;]) -> usize {
    eval if defined!(_WIN32) {
        // a closed standard handle keeps its value (Wine hands out a stale one)
        if h.value == 0 || h.value == -1 || h.value == stdout().value || h.value == stderr().value || h.value == stdin().value {
            return bytes.size()
        }

        cold::trap_misuse(winerror::ERROR_INVALID_HANDLE as i32)
    } else if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        if h.value >= 0 && h.value <= 2 {
            return bytes.size()
        }

        cold::trap_misuse(posix_errno::EBADF)
    }

    return 0
}

// buffers one vectored call takes; the rest wait for the caller's next call
priv eval V_MAX: usize = 16

priv fn read_v_posix(h: RawHandle, bufs: [[u8;];]) panic(FsError!) -> usize {
    eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        var iov: [posix_types::IoVec; 16]
        var n: usize = 0
        while n < bufs.size() && n < V_MAX {
            unsafe {
                iov[n].iov_base = bufs[n].data() as unsafe *void
                iov[n].iov_len = bufs[n].size()
            }
            ++n
        }
        const unsafe *v = unsafe &iov[0]
        loop {
            const r = unsafe posix_libc::readv(h.value as i32, v, n as i32)
            if r != -1 { return r as usize }
            cold::fs_errno_trap_intr()
        }
    } else {
        return 0
    }
}

priv fn write_v_posix(h: RawHandle, bufs: [[const u8;];]) panic(FsError!) -> usize {
    eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        var iov: [posix_types::IoVec; 16]
        var n: usize = 0
        while n < bufs.size() && n < V_MAX {
            unsafe {
                iov[n].iov_base = bufs[n].data() as unsafe *const void as unsafe *void
                iov[n].iov_len = bufs[n].size()
            }
            ++n
        }
        const unsafe *v = unsafe &iov[0]
        loop {
            const r = unsafe posix_libc::writev(h.value as i32, v, n as i32)
            if r != -1 { return r as usize }
            cold::fs_errno_trap_intr()
        }
    } else {
        return 0
    }
}

// Windows has no vectored call for a synchronous handle (ReadFileScatter
// needs page-sized buffers and an unbuffered, overlapped file): one call per
// buffer, stopping at the first short one.
priv fn read_v_windows(h: RawHandle, bufs: [[u8;];]) panic(FsError!) -> usize {
    var total: usize = 0
    for var i: usize = 0; i < bufs.size() && i < V_MAX; ++i {
        var b = bufs[i]
        const n = read(h, &b)
        total += n
        if n < b.size() { break }
    }
    return total
}

priv fn write_v_windows(h: RawHandle, bufs: [[const u8;];]) panic(FsError!) -> usize {
    var total: usize = 0
    for var i: usize = 0; i < bufs.size() && i < V_MAX; ++i {
        const n = write(h, bufs[i])
        total += n
        if n < bufs[i].size() { break }
    }
    return total
}

priv fn read_v_else(h: RawHandle, bufs: [[u8;];]) panic(FsError!) -> usize {
    return read_v_windows(h, bufs)
}

priv fn write_v_else(h: RawHandle, bufs: [[const u8;];]) panic(FsError!) -> usize {
    return write_v_windows(h, bufs)
}

eval if defined!(__wasi__) {
    // WASI reads and writes take a vector of buffers, so one buffer is a vector of one.
    priv fn read_wasi(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize {
        if buf.size() == 0 { return 0 }
        var iov: wasi::IoVec
        var n: u32 = 0
        iov.buf = unsafe &buf[0]
        iov.buf_len = buf.size() as u32
        const r = unsafe wasi::fd_read(h.value as i32, unsafe &iov, 1, unsafe &n)
        if r != 0 { cold::fs_ret_trap(r) }
        return n as usize
    }

    priv fn write_wasi(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize {
        if bytes.size() == 0 { return 0 }
        var iov: wasi::CIoVec
        var n: u32 = 0
        iov.buf = unsafe &bytes[0]
        iov.buf_len = bytes.size() as u32
        const r = unsafe wasi::fd_write(h.value as i32, unsafe &iov, 1, unsafe &n)
        if r != 0 { cold::fs_ret_trap(r) }
        return n as usize
    }

    priv fn read_v_wasi(h: RawHandle, bufs: [[u8;];]) panic(FsError!) -> usize {
        var iov: [wasi::IoVec; 16]
        var k: usize = 0
        var n: u32 = 0
        for var i: usize = 0; i < bufs.size() && k < V_MAX; ++i {
            if bufs[i].size() == 0 { continue }
            iov[k].buf = unsafe &bufs[i][0]
            iov[k].buf_len = bufs[i].size() as u32
            ++k
        }
        if k == 0 { return 0 }
        const r = unsafe wasi::fd_read(h.value as i32, unsafe &iov[0], k, unsafe &n)
        if r != 0 { cold::fs_ret_trap(r) }
        return n as usize
    }

    priv fn write_v_wasi(h: RawHandle, bufs: [[const u8;];]) panic(FsError!) -> usize {
        var iov: [wasi::CIoVec; 16]
        var k: usize = 0
        var n: u32 = 0
        for var i: usize = 0; i < bufs.size() && k < V_MAX; ++i {
            if bufs[i].size() == 0 { continue }
            iov[k].buf = unsafe &bufs[i][0]
            iov[k].buf_len = bufs[i].size() as u32
            ++k
        }
        if k == 0 { return 0 }
        const r = unsafe wasi::fd_write(h.value as i32, unsafe &iov[0], k, unsafe &n)
        if r != 0 { cold::fs_ret_trap(r) }
        return n as usize
    }

    // Moves the position of `h` to `to` and returns where it was. Preview 1
    // as bound has no positioned read or write: seek, do it, seek back. A
    // WASI program has one thread, so nothing moves the position between.
    priv fn seek_wasi(h: RawHandle, to: u64) panic(FsError!) -> u64 {
        var was: u64 = 0
        var at: u64 = 0
        var r = unsafe wasi::fd_seek(h.value as i32, 0, wasip1::WHENCE_CUR as u8, unsafe &was)
        if r != 0 { cold::fs_ret_trap(r) }
        r = unsafe wasi::fd_seek(h.value as i32, to as i64, wasip1::WHENCE_SET as u8, unsafe &at)
        if r != 0 { cold::fs_ret_trap(r) }
        return was
    }

    priv fn read_at_wasi(h: RawHandle, @inout buf: [u8;], offset: u64) panic(FsError!) -> usize {
        const was = seek_wasi(h, offset)
        const n = read_wasi(h, &buf)
        seek_wasi(h, was)
        return n
    }

    priv fn write_at_wasi(h: RawHandle, bytes: [const u8;], offset: u64) panic(FsError!) -> usize {
        const was = seek_wasi(h, offset)
        const n = write_wasi(h, bytes)
        seek_wasi(h, was)
        return n
    }
}

eval if defined!(_WIN32) {
    // An OVERLAPPED that carries `offset`. Its two offset words sit after
    // two pointer-sized words, low half first.
    priv fn overlapped_at(offset: u64) -> win_types::OVERLAPPED {
        var ov: win_types::OVERLAPPED
        unsafe {
            const unsafe *words = (unsafe &ov) as unsafe *void as unsafe *u8
            *((words + 2 * sizeof usize) as unsafe *u64) = offset
        }
        return ov
    }

    // The file position of `hh`, set to `to` when `set` holds.
    priv fn position(hh: win_types::HANDLE, to: i64, set: bool) panic(FsError!) -> i64 {
        var want: win_types::LARGE_INTEGER
        var got: win_types::LARGE_INTEGER
        want.QuadPart = to
        const how = if set => winbase::FILE_BEGIN else => winbase::FILE_CURRENT
        if unsafe win::SetFilePointerEx(hh, want, unsafe &got, how) == 0 { cold::fs_bool_trap() }
        return got.QuadPart
    }

    // ReadFile and WriteFile take the offset in an OVERLAPPED. On a
    // synchronous handle that also moves the file position, so it is read
    // first and put back.
    priv fn read_at_windows(h: RawHandle, @inout buf: [u8;], offset: u64) panic(FsError!) -> usize {
        if buf.size() == 0 { return 0 }
        const unsafe *hh = unsafe ((h.value as usize) as unsafe *void)
        var ov = overlapped_at(offset)
        var n: win_types::DWORD = 0
        const was = position(hh, 0, false)
        const ok = unsafe win::ReadFile(hh, unsafe &buf[0], cold::clamp_u32(buf.size()), unsafe &n, unsafe &ov)
        const code = cold::win_code()
        position(hh, was, true)
        if ok == 0 && code != winerror::ERROR_HANDLE_EOF as i32 {
            cold::trap_misuse(code)
            cold::fail_fs(code)
        }
        return n as usize
    }

    priv fn write_at_windows(h: RawHandle, bytes: [const u8;], offset: u64) panic(FsError!) -> usize {
        if bytes.size() == 0 { return 0 }
        const unsafe *hh = unsafe ((h.value as usize) as unsafe *void)
        var ov = overlapped_at(offset)
        var n: win_types::DWORD = 0
        const was = position(hh, 0, false)
        const ok = unsafe win::WriteFile(hh, unsafe &bytes[0], cold::clamp_u32(bytes.size()), unsafe &n, unsafe &ov)
        const code = cold::win_code()
        position(hh, was, true)
        if ok == 0 {
            cold::trap_misuse(code)
            cold::fail_fs(code)
        }
        return n as usize
    }
}

// --- no OS: console slots, pipe ends and UEFI files ---------------------------

eval if backend!(uefi, legacy16, legacy, freestanding) {
    // A handle here is a console slot (0 to 2), a pipe end (odd past 2, see
    // standin/pipe.k) or a file: on UEFI the address of its
    // EFI_FILE_PROTOCOL, on a legacy BIOS that of its FAT record
    // (standin/fat.k); both are aligned.
    priv inline fn is_file(h: RawHandle) -> bool {
        eval if backend!(uefi, legacy16, legacy) {
            return h.value > 2 && !standin_pipe::is_pipe(h.value)
        }
        return false
    }

    priv fn read_else(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize {
        if standin_pipe::is_pipe(h.value) {
            const n = standin_pipe::pipe_read(h.value, &buf)
            if n < 0 { cold::fail_would_block() }
            return n as usize
        }

        eval if defined!(__UEFI__) {
            if is_file(h) {
                return efi_read(h, &buf)
            }
        }
        eval if backend!(legacy16, legacy) {
            const read? = fat_read
            if read != null && is_file(h) {
                if buf.size() == 0 { return 0 }
                return (read ?? fat_read_none)(h.value, unsafe (&buf[0] as unsafe *u8), buf.size())
            }
        }
        return standin_console::console_read(h.value, &buf)
    }

    priv fn write_else(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize {
        if standin_pipe::is_pipe(h.value) {
            const n = standin_pipe::pipe_write(h.value, bytes)
            if n == standin_pipe::BROKEN_PIPE { cold::fail_broken_pipe() }
            if n < 0 { cold::fail_would_block() }
            return n as usize
        }

        eval if defined!(__UEFI__) {
            if is_file(h) {
                // an append handle's every write goes to the end, wherever another handle left it
                if (h.value & EFI_APPEND) != 0 {
                    efi_position(h, EFI_END)
                }

                return efi_write(h, bytes)
            }
        }
        eval if backend!(legacy16, legacy) {
            const write? = fat_write
            if write != null && is_file(h) {
                var p: unsafe *const u8 = &null
                if bytes.size() != 0 { p = unsafe (&bytes[0] as unsafe *const u8) }
                return (write ?? fat_write_none)(h.value, p, bytes.size(), true)
            }
        }
        return standin_console::console_write(h.value, bytes)
    }

    priv fn read_at_else(h: RawHandle, @inout buf: [u8;], offset: u64) panic(FsError!) -> usize {
        eval if defined!(__UEFI__) {
            if is_file(h) {
                const was = efi_position(h, null)
                efi_position(h, offset)
                const n = efi_read(h, &buf)
                efi_position(h, was)
                return n
            }
        }
        eval if backend!(legacy16, legacy) {
            const seek? = fat_seek
            if seek != null && is_file(h) {
                const at = seek ?? fat_seek_none
                const was = at(h.value, null)
                at(h.value, offset)
                var n: usize = 0
                try {
                    n = read_else(h, &buf)
                } catch e {
                    at(h.value, was)
                    panic e
                }
                at(h.value, was)
                return n
            }
        }
        return read_else(h, &buf)
    }

    priv fn write_at_else(h: RawHandle, bytes: [const u8;], offset: u64) panic(FsError!) -> usize {
        eval if defined!(__UEFI__) {
            if is_file(h) {
                const was = efi_position(h, null)
                efi_position(h, offset)
                const n = efi_write(h, bytes)
                efi_position(h, was)
                return n
            }
        }
        eval if backend!(legacy16, legacy) {
            const seek? = fat_seek
            const write? = fat_write
            if seek != null && write != null && is_file(h) {
                const at = seek ?? fat_seek_none
                const was = at(h.value, null)
                at(h.value, offset)
                var n: usize = 0
                try {
                    var p: unsafe *const u8 = &null
                if bytes.size() != 0 { p = unsafe (&bytes[0] as unsafe *const u8) }
                    // a positioned write ignores append
                    n = (write ?? fat_write_none)(h.value, p, bytes.size(), false)
                } catch e {
                    at(h.value, was)
                    panic e
                }
                at(h.value, was)
                return n
            }
        }
        return write_else(h, bytes)
    }

    priv fn close_raw_else(h: RawHandle) panic(FsError!) {
        if standin_pipe::is_pipe(h.value) {
            standin_pipe::pipe_close(h.value)
            return
        }

        eval if defined!(__UEFI__) {
            // after ExitBootServices the protocol's code may be gone: nothing to call
            if is_file(h) && efi_boot() != &null {
                const unsafe *f = efi_file(h)
                unsafe f->Close(f)
            }
        }
        eval if backend!(legacy16, legacy) {
            const close? = fat_close
            if close != null && is_file(h) {
                (close ?? fat_close_none)(h.value)
            }
        }
    }

    priv fn close_else(@move h: Handle) panic(FsError!) {
        close_raw_else(Handle::release(h))
    }
}

eval if backend!(legacy16, legacy) {
    // The FAT driver's file calls (standin/fat.k), set when it mounts: the
    // driver is reached through them only, so a program that never opens a
    // file links none of it. A handle above 2 that is not a pipe end is a
    // FAT record once they are set.
    prot static fat_read:  (fn(isize, unsafe *u8, usize) panic(FsError!) -> usize)? = null
    prot static fat_write: (fn(isize, unsafe *const u8, usize, bool) panic(FsError!) -> usize)? = null
    prot static fat_seek:  (fn(isize, u64?) panic(FsError!) -> u64)? = null
    prot static fat_close: (fn(isize) panic(FsError!))? = null

    // what `??` needs on the far side of a hook that the test above set
    priv fn fat_read_none(h: isize, p: unsafe *u8, n: usize) panic(FsError!) -> usize { return 0 }
    priv fn fat_write_none(h: isize, p: unsafe *const u8, n: usize, append: bool) panic(FsError!) -> usize { return 0 }
    priv fn fat_seek_none(h: isize, to: u64?) panic(FsError!) -> u64 { return 0 }
    priv fn fat_close_none(h: isize) panic(FsError!) { }
}

eval if defined!(__UEFI__) {
    /// The boot services, or null once ExitBootServices has run.
    prot fn efi_boot() -> unsafe *efi_spec::EFI_BOOT_SERVICES {
        const unsafe *st = efi_image::system_table()
        if st == &null {
            return &null
        }

        return unsafe st->BootServices
    }

    /// The bit of a file handle's value that marks it opened for appending.
    /// The firmware has no append mode; an EFI_FILE_PROTOCOL comes from the
    /// pool, 8-aligned, so the value's low 3 bits are free (bits 0 and 1
    /// stay clear, which is how a file differs from a pipe end).
    prot eval EFI_APPEND: isize = 4
    /// SetPosition's end of file.
    prot eval EFI_END: u64 = 0xFFFFFFFFFFFFFFFF

    /// The file `h` names.
    prot inline fn efi_file(h: RawHandle) -> unsafe *efi_misc::EFI_FILE_PROTOCOL {
        return unsafe (((h.value & ~(7 as isize)) as usize) as unsafe *efi_misc::EFI_FILE_PROTOCOL)
    }

    /// Raises EFI status `r` unless it is a success.
    prot fn efi_check(r: efi_base::EFI_STATUS) panic(FsError!) {
        if (r as isize) < 0 {
            cold::fail_fs(cold::efi_code(r as usize))
        }
    }

    /// Raises when the file system is gone: after ExitBootServices a file
    /// is run-time state that no longer exists.
    prot fn efi_live() panic(FsError!) {
        if efi_boot() == &null {
            cold::fail_fs(cold::efi_code(efi_base::EFI_UNSUPPORTED as usize))
        }
    }

    // One Read of file `h`.
    priv fn efi_read(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize {
        efi_live()
        if buf.size() == 0 {
            return 0
        }

        const unsafe *f = efi_file(h)
        var n = cold::clamp_max(buf.size(), 0x7FFFFFFF) as cold::EfiUintn
        efi_check(unsafe f->Read(f, unsafe &n, unsafe (&buf[0] as unsafe *void)))
        return n as usize
    }

    // One Write of file `h`.
    priv fn efi_write(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize {
        efi_live()
        if bytes.size() == 0 {
            return 0
        }

        const unsafe *f = efi_file(h)
        var n = cold::clamp_max(bytes.size(), 0x7FFFFFFF) as cold::EfiUintn
        efi_check(unsafe f->Write(f, unsafe &n, unsafe (&bytes[0] as unsafe *const void as unsafe *void)))
        return n as usize
    }

    /// The position of file `h`, or `to` once it is moved there. A
    /// directory can be moved to 0 only and has no position to ask for.
    prot fn efi_position(h: RawHandle, to: u64?) panic(FsError!) -> u64 {
        efi_live()
        const unsafe *f = efi_file(h)
        if to != null {
            efi_check(unsafe f->SetPosition(f, to))
            if to != EFI_END {
                return to
            }
        }

        var at: u64 = 0
        efi_check(unsafe f->GetPosition(f, unsafe &at))
        return at
    }
}
