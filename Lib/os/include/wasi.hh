/* --- The Kairo Project ----------------------- Lib/os/include/wasi.hh --- *
 *
 *   The C++ side of os::wasi: WASI preview 1's imports, from wasi-libc's
 *   <wasi/api.h>, under their plain names in namespace os, and the headers of
 *   the POSIX calls wasi-libc has over the preopened directories. Each is a thin
 *   forwarder, so the Kairo side never names a `__wasi_` symbol. Every call
 *   returns the WASI errno (0 on success); results come back through the
 *   pointer arguments.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#ifdef __wasi__

#ifndef __wasip1__
#define __wasip1__ 1
#endif

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <wasi/api.h>

#include "wasi_values.hh"

namespace os {

using wasi_iovec = __wasi_iovec_t;
using wasi_ciovec = __wasi_ciovec_t;
using wasi_subscription = __wasi_subscription_t;
using wasi_event = __wasi_event_t;
using wasi_errno = __wasi_errno_t;

/* Types Kairo names through os for wasi-libc's POSIX calls: an alias is always in view of this header. */
using DIR_alias = ::DIR;
using dirent_s = struct ::dirent;
using mode_t_alias = ::mode_t;
using stat_t = struct ::stat;
using timespec_s = struct ::timespec;
/* As posix.hh's: a timespec from 64-bit seconds and nanoseconds (time_t is
 * 64 bits here, so it always fits). */
inline bool timespec_set(timespec_s *t, long long sec, long long nsec) {
    t->tv_sec = static_cast<time_t>(sec);
    t->tv_nsec = static_cast<long>(nsec);
    return static_cast<long long>(t->tv_sec) == sec;
}

inline wasi_errno wasi_fd_read(int fd, const wasi_iovec *iovs, size_t n, __wasi_size_t *nread) {
    return __wasi_fd_read(fd, iovs, n, nread);
}
inline wasi_errno wasi_fd_write(int fd, const wasi_ciovec *iovs, size_t n, __wasi_size_t *nwritten) {
    return __wasi_fd_write(fd, iovs, n, nwritten);
}
inline wasi_errno wasi_fd_close(int fd) { return __wasi_fd_close(fd); }
inline wasi_errno wasi_fd_seek(int fd, int64_t offset, uint8_t whence, uint64_t *newoffset) {
    return __wasi_fd_seek(fd, offset, whence, newoffset);
}
inline wasi_errno wasi_path_open(int fd, uint32_t dirflags, const char *path, uint16_t oflags,
                                 uint64_t rights_base, uint64_t rights_inheriting, uint16_t fdflags, int *opened) {
    return __wasi_path_open(fd, dirflags, path, oflags, rights_base, rights_inheriting, fdflags, opened);
}
inline wasi_errno wasi_clock_time_get(uint32_t id, uint64_t precision, uint64_t *time) {
    return __wasi_clock_time_get(id, precision, time);
}
inline wasi_errno wasi_random_get(uint8_t *buf, size_t len) { return __wasi_random_get(buf, len); }
inline wasi_errno wasi_poll_oneoff(const wasi_subscription *in, wasi_event *out, size_t nsubscriptions,
                                   __wasi_size_t *nevents) {
    return __wasi_poll_oneoff(in, out, nsubscriptions, nevents);
}
[[noreturn]] inline void wasi_proc_exit(uint32_t code) { __wasi_proc_exit(code); }
inline wasi_errno wasi_args_get(uint8_t **argv, uint8_t *argv_buf) { return __wasi_args_get(argv, argv_buf); }
inline wasi_errno wasi_args_sizes_get(__wasi_size_t *argc, __wasi_size_t *buf_size) {
    return __wasi_args_sizes_get(argc, buf_size);
}
inline wasi_errno wasi_environ_get(uint8_t **environ_, uint8_t *environ_buf) {
    return __wasi_environ_get(environ_, environ_buf);
}
inline wasi_errno wasi_environ_sizes_get(__wasi_size_t *count, __wasi_size_t *buf_size) {
    return __wasi_environ_sizes_get(count, buf_size);
}

/* errno of the calling thread. wasi-libc's values are the WASI errno codes. */
inline int err() { return errno; }
inline void set_err(int e) { errno = e; }

} // namespace os

#endif /* __wasi__ */
