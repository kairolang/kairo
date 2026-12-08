/// --- The Kairo Project -------------------------- Lib/os/wasi/api.k --- ///
///
///   os::wasi::api: the WASI preview 1 imports os binds.
///   fd_read, fd_write, path_open, clock_time_get, random_get, poll_oneoff, proc_exit, args and environ, each
///   returning the WASI errno, and errno itself for wasi-libc's calls. The constants are os::wasi::wasip1.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__wasi__) {
    ffi "c++" import "../include/wasi.hh" as c

    import builtin::ctypes::c_char

    /// `__wasi_iovec_t`: a buffer fd_read fills.
    pub type IoVec = c::os::wasi_iovec
    /// `__wasi_ciovec_t`: a buffer fd_write reads.
    pub type CIoVec = c::os::wasi_ciovec
    /// `__wasi_subscription_t`, for poll_oneoff.
    pub type Subscription = c::os::wasi_subscription
    /// `__wasi_event_t`, what poll_oneoff reports.
    pub type Event = c::os::wasi_event

    // Every call returns the WASI errno, 0 on success; a result comes back
    // through its last pointer argument.

    pub inline fn fd_read(fd:    i32,
                          iovs:  unsafe *const IoVec,
                          n:     usize,
                          nread: unsafe *u32) unsafe -> u16 {
        return c::os::wasi_fd_read(fd, iovs, n, nread)
    }

    pub inline fn fd_write(fd:       i32,
                           iovs:     unsafe *const CIoVec,
                           n:        usize,
                           nwritten: unsafe *u32) unsafe -> u16 {
        return c::os::wasi_fd_write(fd, iovs, n, nwritten)
    }

    pub inline fn fd_close(fd: i32) -> u16 {
        return c::os::wasi_fd_close(fd)
    }

    pub inline fn fd_seek(fd: i32, offset: i64, whence: u8, newoffset: unsafe *u64) unsafe -> u16 {
        return c::os::wasi_fd_seek(fd, offset, whence, newoffset)
    }

    pub inline fn path_open(fd:                i32,
                            dirflags:          u32,
                            path:              unsafe *const c_char,
                            oflags:            u16,
                            rights_base:       u64,
                            rights_inheriting: u64,
                            fdflags:           u16,
                            opened:            unsafe *i32) unsafe -> u16 {
        return c::os::wasi_path_open(
            fd,
            dirflags,
            path,
            oflags,
            rights_base,
            rights_inheriting,
            fdflags,
            opened,
        )
    }

    pub inline fn clock_time_get(id: u32, precision: u64, time: unsafe *u64) unsafe -> u16 {
        return c::os::wasi_clock_time_get(id, precision, time)
    }

    pub inline fn random_get(buf: unsafe *u8, len: usize) unsafe -> u16 {
        return c::os::wasi_random_get(buf, len)
    }

    pub inline fn poll_oneoff(subs:    unsafe *const Subscription,
                              out:     unsafe *Event,
                              n:       usize,
                              nevents: unsafe *u32) unsafe -> u16 {
        return c::os::wasi_poll_oneoff(subs, out, n, nevents)
    }

    /// errno of the calling thread, which wasi-libc's calls set. Its values are the WASI errno codes.
    pub inline fn err() -> i32 {
        return c::os::err()
    }

    pub inline fn set_err(e: i32) {
        c::os::set_err(e)
    }

    pub inline fn proc_exit(code: u32) -> ! {
        c::os::wasi_proc_exit(code)
    }

    pub inline fn args_get(argv: unsafe *unsafe *u8, argv_buf: unsafe *u8) unsafe -> u16 {
        return c::os::wasi_args_get(argv, argv_buf)
    }

    pub inline fn args_sizes_get(argc: unsafe *u32, buf_size: unsafe *u32) unsafe -> u16 {
        return c::os::wasi_args_sizes_get(argc, buf_size)
    }

    pub inline fn environ_get(environ: unsafe *unsafe *u8, environ_buf: unsafe *u8) unsafe -> u16 {
        return c::os::wasi_environ_get(environ, environ_buf)
    }

    pub inline fn environ_sizes_get(count: unsafe *u32, buf_size: unsafe *u32) unsafe -> u16 {
        return c::os::wasi_environ_sizes_get(count, buf_size)
    }
}
