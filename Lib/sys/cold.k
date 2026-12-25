/// --- The Kairo Project ----------------------------- Lib/sys/cold.k --- ///
///
///   sys::cold: what a sys function calls when its os call fails. The code
///   is read here, never on the path that succeeded: each function below is
///   out of line, reads the code as its first step, and returns only when
///   its caller must repeat the call.
///
///   One function exists per panic set, per way an os function shows
///   failure, with and without the misused-handle trap, and with and without
///   a return for an interrupted call:
///       <set>_<capture>[_trap][_intr]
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
    import os::posix::errno as os_errno
    import os::posix::libc as os_libc
    import os::posix::misc as os_misc
    import os::posix::types as os_types
}

eval if defined!(_WIN32) {
    import os::windows::sys as os_win
    import os::windows::winerror_error as os_winerror
    import os::windows::winerror_misc as os_wsaerror
}

eval if defined!(__wasi__) {
    import os::wasi::api as os_wasi
    import os::wasi::wasip1 as os_wasip1
}

eval if defined!(__UEFI__) {
    import os::uefi::image as os_efi_image
    import os::uefi::uefibasetype as os_efi

    /// The firmware's UINTN: a size or count it reads or writes through a pointer.
    eval if defined!(__i386__) {
        pub type EfiUintn = u32
    } else {
        pub type EfiUintn = u64
    }

    /// Runs `f` where firmware may be called (os::uefi::image::
    /// firmware_call): from a thread other than main, on the firmware gate's
    /// own stack, one such call at a time. Every Boot Services, Runtime
    /// Services or protocol call of sys goes through here; `f` captures what
    /// it reads and writes by pointer (`|*|`).
    pub fn firmware(f: fn()) {
        unsafe os_efi_image::firmware_call(
            firmware_entry,
            unsafe (&f as unsafe *const fn() as unsafe *void),
        )
    }

    priv fn firmware_entry(p: unsafe *void) {
        const *f = unsafe (p as unsafe *fn() as *fn())
        (*f)()
    }
}

// after the os families: on the musl targets a C struct loses its members when
// another library's C headers are brought in ahead of the family's own
import builtin::alloc_raw::oom_retry

/// The lowest value a raw Linux syscall returns for a failure, as an
/// unsigned number: -4095. Never test `r < 0`: a 32-bit mmap can return an
/// address with the top bit set.
pub eval ERR_MIN: usize = (-4095 as isize) as usize

// --- codes ----------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    /// errno of the call that just failed.
    pub inline fn libc_code() -> i32 {
        return os_libc::err()
    }

    pub inline fn path_error(nul: bool) -> i32 {
        return invalid_input()
    }

    /// The code a library check raises for bad input.
    pub inline fn invalid_input() -> i32 {
        return os_errno::EINVAL
    }

    pub inline fn interrupted(code: i32) -> bool {
        return code == os_errno::EINTR
    }

    /// Whether `code` says a non-blocking call had nothing to do now.
    pub inline fn would_block(code: i32) -> bool {
        return code == os_errno::EAGAIN || code == os_errno::EWOULDBLOCK
    }

    /// Stops the program for a code only a caller's bug gives: a handle that
    /// is not open, an address outside the program.
    pub fn trap_misuse(code: i32) {
        if code == os_errno::EBADF {
            crash!("sys: a call was given a handle that is not open")
        }

        if code == os_errno::EFAULT {
            crash!("sys: a call was given an address outside the program")
        }
    }

    pub inline fn interrupted_errno() -> bool {
        return libc_code() == os_errno::EINTR
    }

    priv fn is_directory(fd: i32) -> bool {
        var st: os_types::Stat
        return unsafe os_libc::fstat(fd, unsafe &st) == 0
            && (st.st_mode & os_misc::S_IFMT) == os_misc::S_IFDIR
    }

    /// For EBADF from a call that a directory opened only to reach what is
    /// under it refuses with the code of a closed handle: raises
    /// `PermissionDenied` when `fd` is a directory and returns when it is
    /// not, so that a closed handle still stops the program.
    pub fn deny_search(fd: i32) panic(PermissionDenied) {
        if is_directory(fd) {
            panic PermissionDenied { code: os_errno::EACCES }
        }
    }

    /// The code an operation submitted to `sys::poll` ends with: EACCES
    /// where `deny_search` would raise, else `code`.
    pub fn search_code(code: i32, fd: i32) -> i32 {
        if code == os_errno::EBADF && is_directory(fd) {
            return os_errno::EACCES
        }

        return code
    }

    /// `deny_search` for a call written by hand, which may fail with any code.
    pub fn deny_search_if(code: i32, fd: i32) panic(PermissionDenied) {
        if code == os_errno::EBADF {
            deny_search(fd)
        }
    }

    /// `deny_search` for a copy from `from` to `to`, where both are open: a
    /// closed one stops the program whatever the other is.
    pub fn deny_search_copy(from: i32, to: i32) panic(PermissionDenied) {
        var st: os_types::Stat
        if unsafe os_libc::fstat(from, unsafe &st) == 0
            && unsafe os_libc::fstat(to, unsafe &st) == 0 {
            deny_search(from)
            deny_search(to)
        }
    }

    pub inline fn interrupted_null() -> bool {
        return libc_code() == os_errno::EINTR
    }

    pub inline fn interrupted_sentinel() -> bool {
        return libc_code() == os_errno::EINTR
    }

    pub inline fn interrupted_ret(r: i32) -> bool {
        return r == os_errno::EINTR
    }
} else if defined!(_WIN32) {
    /// GetLastError of the call that just failed.
    pub inline fn win_code() -> i32 {
        return os_win::GetLastError() as i32
    }

    /// WSAGetLastError of the socket call that just failed.
    pub inline fn wsa_code() -> i32 {
        return os_win::WSAGetLastError()
    }

    /// The Win32 code of an NTSTATUS.
    pub inline fn nt_code(status: i32) -> i32 {
        return os_win::RtlNtStatusToDosError(status) as i32
    }

    /// The code for a path holder that is `invalid()`: a zero byte is bad
    /// input, bytes that are not WTF-8 are a bad name.
    pub inline fn path_error(nul: bool) -> i32 {
        if nul {
            return os_winerror::ERROR_INVALID_PARAMETER as i32
        }

        return os_winerror::ERROR_INVALID_NAME as i32
    }

    pub inline fn invalid_input() -> i32 {
        return os_winerror::ERROR_INVALID_PARAMETER as i32
    }

    pub inline fn interrupted(code: i32) -> bool {
        return code == os_wsaerror::WSAEINTR
    }

    pub inline fn would_block(code: i32) -> bool {
        return code == os_winerror::ERROR_NO_DATA as i32 || code == os_wsaerror::WSAEWOULDBLOCK
    }

    pub fn trap_misuse(code: i32) {
        if code == os_winerror::ERROR_INVALID_HANDLE as i32 || code == os_wsaerror::WSAENOTSOCK {
            crash!("sys: a call was given a handle that is not open")
        }

        if code == os_winerror::ERROR_NOACCESS as i32 || code == os_wsaerror::WSAEFAULT {
            crash!("sys: a call was given an address outside the program")
        }
    }
} else if defined!(__wasi__) {
    /// errno of the wasi-libc call that just failed.
    pub inline fn libc_code() -> i32 {
        return os_wasi::err()
    }

    pub inline fn path_error(nul: bool) -> i32 {
        return invalid_input()
    }

    pub inline fn invalid_input() -> i32 {
        return os_wasip1::ERRNO_INVAL
    }

    pub inline fn interrupted_errno() -> bool {
        return libc_code() == os_wasip1::ERRNO_INTR
    }

    pub inline fn interrupted_null() -> bool {
        return libc_code() == os_wasip1::ERRNO_INTR
    }

    pub inline fn interrupted(code: i32) -> bool {
        return code == os_wasip1::ERRNO_INTR
    }

    pub inline fn would_block(code: i32) -> bool {
        return code == os_wasip1::ERRNO_AGAIN
    }

    pub fn trap_misuse(code: i32) {
        if code == os_wasip1::ERRNO_BADF {
            crash!("sys: a call was given a handle that is not open")
        }

        if code == os_wasip1::ERRNO_FAULT {
            crash!("sys: a call was given an address outside the program")
        }
    }

    pub inline fn interrupted_ret(r: u16) -> bool {
        return r as i32 == os_wasip1::ERRNO_INTR
    }

    // the stand-in pipe's conditions (standin/pipe.k), raised as WASI's own
    // EAGAIN and EPIPE, so a caller tells them apart as on any other handle
    pub eval BROKEN_PIPE_CODE: i32 = os_wasip1::ERRNO_PIPE

    /// A pipe end that would have to wait.
    @cold_path @no_inline
    pub fn fail_would_block() panic(FsError!) {
        fail_fs(os_wasip1::ERRNO_AGAIN)
    }

    /// A write to a pipe whose read end is closed.
    @cold_path @no_inline
    pub fn fail_broken_pipe() panic(FsError!) {
        fail_fs(BROKEN_PIPE_CODE)
    }
} else {
    pub inline fn path_error(nul: bool) -> i32 {
        return invalid_input()
    }

    // no os: a stand-in raises its own errors, with these codes (error.k
    // keeps them, and translates them)
    pub eval WOULD_BLOCK_CODE:   i32 = SYS_WOULD_BLOCK
    pub eval BROKEN_PIPE_CODE:   i32 = SYS_BROKEN_PIPE
    pub eval INVALID_INPUT_CODE: i32 = SYS_INVALID_INPUT

    pub inline fn invalid_input() -> i32 {
        eval if defined!(__UEFI__) {
            return efi_code(os_efi::EFI_INVALID_PARAMETER as usize)
        }

        return INVALID_INPUT_CODE
    }

    pub inline fn interrupted(code: i32) -> bool {
        return false
    }

    pub inline fn would_block(code: i32) -> bool {
        return code == WOULD_BLOCK_CODE
    }

    pub fn trap_misuse(code: i32) { }

    /// A pipe end that would have to wait: what a non-blocking handle of a
    /// hosted target raises (EAGAIN), since nothing here could wake a wait.
    @cold_path @no_inline
    pub fn fail_would_block() panic(FsError!) {
        panic IoError { kind: ErrorKind::ResourceLimit, code: WOULD_BLOCK_CODE }
    }

    /// A write to a pipe whose read end is closed (EPIPE).
    @cold_path @no_inline
    pub fn fail_broken_pipe() panic(FsError!) {
        panic IoError { kind: ErrorKind::BrokenPipe, code: BROKEN_PIPE_CODE }
    }

    /// A socket call that would have to wait on a non-blocking socket.
    @cold_path @no_inline
    pub fn fail_net_would_block() panic(NetError!) {
        panic IoError { kind: ErrorKind::ResourceLimit, code: WOULD_BLOCK_CODE }
    }

    /// A socket condition the firmware gives no status for, found by sys
    /// itself: the kind's own type where the net set has one, else an
    /// `IoError` of `kind`, with `code`.
    @cold_path @no_inline
    pub fn fail_net_kind(kind: ErrorKind, code: i32) panic(NetError!) {
        match kind {
            case ErrorKind::NotFound {
                panic NotFound { code: code }
            } case ErrorKind::PermissionDenied {
                panic PermissionDenied { code: code }
            } case ErrorKind::ConnectionRefused {
                panic ConnectionRefused { code: code }
            } case ErrorKind::ConnectionReset {
                panic ConnectionReset { code: code }
            } case ErrorKind::TimedOut {
                panic TimedOut { code: code }
            } case ErrorKind::OutOfMemory {
                panic OutOfMemory { code: code }
            } case ErrorKind::Unsupported {
                panic Unsupported { code: code }
            } default {
                panic IoError { kind: kind, code: code }
            }
        }
    }

    /// A condition the firmware gives no status for, found by sys itself:
    /// `AlreadyExists` when `exists`, a kind that has its own type in the fs
    /// set as that type, else an `IoError` of `kind`, each with `code`.
    @cold_path @no_inline
    pub fn fail_fs_kind(kind: ErrorKind, code: i32, exists: bool) panic(FsError!) {
        if exists {
            panic AlreadyExists { code: code }
        }

        match kind {
            case ErrorKind::AlreadyExists {
                panic AlreadyExists { code: code }
            } case ErrorKind::NotFound {
                panic NotFound { code: code }
            } case ErrorKind::PermissionDenied {
                panic PermissionDenied { code: code }
            } case ErrorKind::Unsupported {
                panic Unsupported { code: code }
            } default {
                panic IoError { kind: kind, code: code }
            }
        }
    }
}

eval if defined!(__linux__) {
    pub inline fn interrupted_neg(r: isize) -> bool {
        return r == -(os_errno::EINTR as isize)
    }

    /// Whether a probed syscall answered that the kernel does not have it.
    pub inline fn probe_enosys(r: isize) -> bool {
        return r == -(os_errno::ENOSYS as isize)
    }

    /// Whether a probed syscall answered EPERM, which an old seccomp profile
    /// gives for a syscall it does not know.
    pub inline fn probe_eperm(r: isize) -> bool {
        return r == -(os_errno::EPERM as isize)
    }

    /// `r` is the same syscall with null arguments. A kernel that has the
    /// call answers EFAULT; EPERM again means a filter blocks it.
    pub inline fn probe_blocked(r: isize) -> bool {
        return r == -(os_errno::EPERM as isize)
    }
}

/// The EFI status `r` as a code: its low 32 bits, which is how the uefi
/// translate table compares the EFI_ constants on 32- and 64-bit firmware.
pub inline fn efi_code(r: usize) -> i32 {
    return (r as u32) as i32
}

// --- lengths --------------------------------------------------------------

/// `n`, or the largest `u32` when it is larger. For a call that returns the
/// count done, so a clamped length is only a short read or write.
pub inline fn clamp_u32(n: usize) -> u32 {
    if n > 0xFFFFFFFF {
        return 0xFFFFFFFF
    }

    return n as u32
}

pub inline fn clamp_i32(n: usize) -> i32 {
    if n > 0x7FFFFFFF {
        return 0x7FFFFFFF
    }

    return n as i32
}

pub inline fn clamp_max(n: usize, max: usize) -> usize {
    if n > max {
        return max
    }

    return n
}

/// Runs the out-of-memory path of the allocator in effect. A plain form
/// that retries calls it between attempts.
@cold_path @no_inline
pub fn oom() {
    oom_retry(0, 1)
}

// --- raising ---------------------------------------------------------------

/// Raises `code` as the fs set: its own type when the set holds it, else an
/// `IoError` with its kind.
@cold_path @no_inline
pub fn fail_fs(code: i32) panic(FsError!) {
    const t = translate(code)
    match t.cond {
        case Cond::NotFound {
            panic NotFound { code: code }
        } case Cond::AlreadyExists {
            panic AlreadyExists { code: code }
        } case Cond::PermissionDenied {
            panic PermissionDenied { code: code }
        } case Cond::Unsupported {
            panic Unsupported { code: code }
        } default {
            panic IoError { kind: demoted(t), code: code }
        }
    }
}

/// Raises `code` as the mem set.
@cold_path @no_inline
pub fn fail_mem(code: i32) panic(MemError!) {
    const t = translate(code)
    match t.cond {
        case Cond::OutOfMemory {
            panic OutOfMemory { code: code }
        } case Cond::PermissionDenied {
            panic PermissionDenied { code: code }
        } case Cond::Unsupported {
            panic Unsupported { code: code }
        } default {
            panic IoError { kind: demoted(t), code: code }
        }
    }
}

/// Raises `code` as the spawn set.
@cold_path @no_inline
pub fn fail_spawn(code: i32) panic(SpawnError!) {
    const t = translate(code)
    match t.cond {
        case Cond::NotFound {
            panic NotFound { code: code }
        } case Cond::PermissionDenied {
            panic PermissionDenied { code: code }
        } case Cond::OutOfMemory {
            panic OutOfMemory { code: code }
        } case Cond::Unsupported {
            panic Unsupported { code: code }
        } default {
            panic IoError { kind: demoted(t), code: code }
        }
    }
}

/// Raises a call's bad input as the spawn set, with the kind set here: a
/// legacy BIOS or a bare machine has no os code that means InvalidInput.
@cold_path @no_inline
pub fn fail_spawn_invalid() panic(SpawnError!) {
    panic IoError { kind: ErrorKind::InvalidInput, code: invalid_input() }
}

/// Raises `code` as the net set: every condition that has a type.
@cold_path @no_inline
pub fn fail_net(code: i32) panic(NetError!) {
    raise_io(io_error(code))
}

// The steps after a failed call, in order: an interrupted call returns to be
// repeated (or to count as done), a misused handle stops the program, and
// anything else is raised.
priv fn raise_fs(code: i32, trap: bool, intr: bool) panic(FsError!) {
    if intr && interrupted(code) {
        return
    }

    if trap {
        trap_misuse(code)
    }

    fail_fs(code)
}

priv fn raise_mem(code: i32, trap: bool, intr: bool) panic(MemError!) {
    if intr && interrupted(code) {
        return
    }

    if trap {
        trap_misuse(code)
    }

    fail_mem(code)
}

priv fn raise_spawn(code: i32, trap: bool, intr: bool) panic(SpawnError!) {
    if intr && interrupted(code) {
        return
    }

    if trap {
        trap_misuse(code)
    }

    fail_spawn(code)
}

priv fn raise_net(code: i32, trap: bool, intr: bool) panic(NetError!) {
    if intr && interrupted(code) {
        return
    }

    if trap {
        trap_misuse(code)
    }

    fail_net(code)
}

// -errno results: Linux's raw calls, and sys::watch's inotify engine on FreeBSD
eval if defined!(__linux__) || defined!(__FreeBSD__) {
    @cold_path @no_inline
    pub fn fs_neg(r: isize) panic(FsError!) {
        raise_fs((-r) as i32, false, false)
    }

    @cold_path @no_inline
    pub fn fs_neg_trap(r: isize) panic(FsError!) {
        raise_fs((-r) as i32, true, false)
    }

    @cold_path @no_inline
    pub fn fs_neg_intr(r: isize) panic(FsError!) {
        raise_fs((-r) as i32, false, true)
    }

    @cold_path @no_inline
    pub fn fs_neg_trap_intr(r: isize) panic(FsError!) {
        raise_fs((-r) as i32, true, true)
    }

    @cold_path @no_inline
    pub fn mem_neg(r: isize) panic(MemError!) {
        raise_mem((-r) as i32, false, false)
    }

    @cold_path @no_inline
    pub fn mem_neg_trap(r: isize) panic(MemError!) {
        raise_mem((-r) as i32, true, false)
    }

    @cold_path @no_inline
    pub fn mem_neg_intr(r: isize) panic(MemError!) {
        raise_mem((-r) as i32, false, true)
    }

    @cold_path @no_inline
    pub fn mem_neg_trap_intr(r: isize) panic(MemError!) {
        raise_mem((-r) as i32, true, true)
    }

    @cold_path @no_inline
    pub fn spawn_neg(r: isize) panic(SpawnError!) {
        raise_spawn((-r) as i32, false, false)
    }

    @cold_path @no_inline
    pub fn spawn_neg_trap(r: isize) panic(SpawnError!) {
        raise_spawn((-r) as i32, true, false)
    }

    @cold_path @no_inline
    pub fn spawn_neg_intr(r: isize) panic(SpawnError!) {
        raise_spawn((-r) as i32, false, true)
    }

    @cold_path @no_inline
    pub fn spawn_neg_trap_intr(r: isize) panic(SpawnError!) {
        raise_spawn((-r) as i32, true, true)
    }

    @cold_path @no_inline
    pub fn net_neg(r: isize) panic(NetError!) {
        raise_net((-r) as i32, false, false)
    }

    @cold_path @no_inline
    pub fn net_neg_trap(r: isize) panic(NetError!) {
        raise_net((-r) as i32, true, false)
    }

    @cold_path @no_inline
    pub fn net_neg_intr(r: isize) panic(NetError!) {
        raise_net((-r) as i32, false, true)
    }

    @cold_path @no_inline
    pub fn net_neg_trap_intr(r: isize) panic(NetError!) {
        raise_net((-r) as i32, true, true)
    }
}

// wasi-libc sets errno the same way, and its imports return the same codes (fs_ret takes them widened)
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasi__) {
    @cold_path @no_inline
    pub fn fs_errno() panic(FsError!) {
        raise_fs(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn fs_errno_trap() panic(FsError!) {
        raise_fs(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn fs_errno_intr() panic(FsError!) {
        raise_fs(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn fs_errno_trap_intr() panic(FsError!) {
        raise_fs(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn fs_null() panic(FsError!) {
        raise_fs(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn fs_null_trap() panic(FsError!) {
        raise_fs(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn fs_null_intr() panic(FsError!) {
        raise_fs(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn fs_null_trap_intr() panic(FsError!) {
        raise_fs(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn fs_sentinel() panic(FsError!) {
        raise_fs(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn fs_sentinel_trap() panic(FsError!) {
        raise_fs(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn fs_sentinel_intr() panic(FsError!) {
        raise_fs(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn fs_sentinel_trap_intr() panic(FsError!) {
        raise_fs(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn fs_ret(r: i32) panic(FsError!) {
        raise_fs(r, false, false)
    }

    @cold_path @no_inline
    pub fn fs_ret_trap(r: i32) panic(FsError!) {
        raise_fs(r, true, false)
    }

    @cold_path @no_inline
    pub fn fs_ret_intr(r: i32) panic(FsError!) {
        raise_fs(r, false, true)
    }

    @cold_path @no_inline
    pub fn fs_ret_trap_intr(r: i32) panic(FsError!) {
        raise_fs(r, true, true)
    }

    @cold_path @no_inline
    pub fn mem_errno() panic(MemError!) {
        raise_mem(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn mem_errno_trap() panic(MemError!) {
        raise_mem(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn mem_errno_intr() panic(MemError!) {
        raise_mem(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn mem_errno_trap_intr() panic(MemError!) {
        raise_mem(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn mem_null() panic(MemError!) {
        raise_mem(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn mem_null_trap() panic(MemError!) {
        raise_mem(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn mem_null_intr() panic(MemError!) {
        raise_mem(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn mem_null_trap_intr() panic(MemError!) {
        raise_mem(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn mem_sentinel() panic(MemError!) {
        raise_mem(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn mem_sentinel_trap() panic(MemError!) {
        raise_mem(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn mem_sentinel_intr() panic(MemError!) {
        raise_mem(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn mem_sentinel_trap_intr() panic(MemError!) {
        raise_mem(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn mem_ret(r: i32) panic(MemError!) {
        raise_mem(r, false, false)
    }

    @cold_path @no_inline
    pub fn mem_ret_trap(r: i32) panic(MemError!) {
        raise_mem(r, true, false)
    }

    @cold_path @no_inline
    pub fn mem_ret_intr(r: i32) panic(MemError!) {
        raise_mem(r, false, true)
    }

    @cold_path @no_inline
    pub fn mem_ret_trap_intr(r: i32) panic(MemError!) {
        raise_mem(r, true, true)
    }

    @cold_path @no_inline
    pub fn spawn_errno() panic(SpawnError!) {
        raise_spawn(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_errno_trap() panic(SpawnError!) {
        raise_spawn(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_errno_intr() panic(SpawnError!) {
        raise_spawn(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn spawn_errno_trap_intr() panic(SpawnError!) {
        raise_spawn(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn net_errno() panic(NetError!) {
        raise_net(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn net_errno_trap() panic(NetError!) {
        raise_net(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn net_errno_intr() panic(NetError!) {
        raise_net(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn net_errno_trap_intr() panic(NetError!) {
        raise_net(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn spawn_null() panic(SpawnError!) {
        raise_spawn(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_null_trap() panic(SpawnError!) {
        raise_spawn(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_null_intr() panic(SpawnError!) {
        raise_spawn(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn spawn_null_trap_intr() panic(SpawnError!) {
        raise_spawn(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn spawn_sentinel() panic(SpawnError!) {
        raise_spawn(libc_code(), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_sentinel_trap() panic(SpawnError!) {
        raise_spawn(libc_code(), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_sentinel_intr() panic(SpawnError!) {
        raise_spawn(libc_code(), false, true)
    }

    @cold_path @no_inline
    pub fn spawn_sentinel_trap_intr() panic(SpawnError!) {
        raise_spawn(libc_code(), true, true)
    }

    @cold_path @no_inline
    pub fn spawn_ret(r: i32) panic(SpawnError!) {
        raise_spawn(r, false, false)
    }

    @cold_path @no_inline
    pub fn spawn_ret_trap(r: i32) panic(SpawnError!) {
        raise_spawn(r, true, false)
    }

    @cold_path @no_inline
    pub fn spawn_ret_intr(r: i32) panic(SpawnError!) {
        raise_spawn(r, false, true)
    }

    @cold_path @no_inline
    pub fn spawn_ret_trap_intr(r: i32) panic(SpawnError!) {
        raise_spawn(r, true, true)
    }
}

eval if defined!(_WIN32) {
    @cold_path @no_inline
    pub fn fs_bool() panic(FsError!) {
        raise_fs(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn fs_bool_trap() panic(FsError!) {
        raise_fs(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn fs_invalid() panic(FsError!) {
        raise_fs(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn fs_invalid_trap() panic(FsError!) {
        raise_fs(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn fs_null() panic(FsError!) {
        raise_fs(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn fs_null_trap() panic(FsError!) {
        raise_fs(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn fs_sentinel() panic(FsError!) {
        raise_fs(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn fs_sentinel_trap() panic(FsError!) {
        raise_fs(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn fs_status(r: i32) panic(FsError!) {
        raise_fs(nt_code(r), false, false)
    }

    @cold_path @no_inline
    pub fn fs_status_trap(r: i32) panic(FsError!) {
        raise_fs(nt_code(r), true, false)
    }

    @cold_path @no_inline
    pub fn fs_wsa() panic(FsError!) {
        raise_fs(wsa_code(), false, false)
    }

    @cold_path @no_inline
    pub fn fs_wsa_trap() panic(FsError!) {
        raise_fs(wsa_code(), true, false)
    }

    @cold_path @no_inline
    pub fn mem_bool() panic(MemError!) {
        raise_mem(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn mem_bool_trap() panic(MemError!) {
        raise_mem(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn mem_invalid() panic(MemError!) {
        raise_mem(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn mem_invalid_trap() panic(MemError!) {
        raise_mem(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn mem_null() panic(MemError!) {
        raise_mem(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn mem_null_trap() panic(MemError!) {
        raise_mem(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn mem_sentinel() panic(MemError!) {
        raise_mem(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn mem_sentinel_trap() panic(MemError!) {
        raise_mem(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn mem_status(r: i32) panic(MemError!) {
        raise_mem(nt_code(r), false, false)
    }

    @cold_path @no_inline
    pub fn mem_status_trap(r: i32) panic(MemError!) {
        raise_mem(nt_code(r), true, false)
    }

    @cold_path @no_inline
    pub fn mem_wsa() panic(MemError!) {
        raise_mem(wsa_code(), false, false)
    }

    @cold_path @no_inline
    pub fn mem_wsa_trap() panic(MemError!) {
        raise_mem(wsa_code(), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_bool() panic(SpawnError!) {
        raise_spawn(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_bool_trap() panic(SpawnError!) {
        raise_spawn(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_invalid() panic(SpawnError!) {
        raise_spawn(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_invalid_trap() panic(SpawnError!) {
        raise_spawn(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_null() panic(SpawnError!) {
        raise_spawn(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_null_trap() panic(SpawnError!) {
        raise_spawn(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_sentinel() panic(SpawnError!) {
        raise_spawn(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_sentinel_trap() panic(SpawnError!) {
        raise_spawn(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_status(r: i32) panic(SpawnError!) {
        raise_spawn(nt_code(r), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_status_trap(r: i32) panic(SpawnError!) {
        raise_spawn(nt_code(r), true, false)
    }

    @cold_path @no_inline
    pub fn spawn_wsa() panic(SpawnError!) {
        raise_spawn(wsa_code(), false, false)
    }

    @cold_path @no_inline
    pub fn spawn_wsa_trap() panic(SpawnError!) {
        raise_spawn(wsa_code(), true, false)
    }

    @cold_path @no_inline
    pub fn net_wsa() panic(NetError!) {
        raise_net(wsa_code(), false, false)
    }

    @cold_path @no_inline
    pub fn net_wsa_trap() panic(NetError!) {
        raise_net(wsa_code(), true, false)
    }

    @cold_path @no_inline
    pub fn net_sentinel() panic(NetError!) {
        raise_net(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn net_sentinel_trap() panic(NetError!) {
        raise_net(win_code(), true, false)
    }

    @cold_path @no_inline
    pub fn net_bool() panic(NetError!) {
        raise_net(win_code(), false, false)
    }

    @cold_path @no_inline
    pub fn net_bool_trap() panic(NetError!) {
        raise_net(win_code(), true, false)
    }
}
