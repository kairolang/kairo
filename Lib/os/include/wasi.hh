/* --- The Kairo Project ----------------------- Lib/os/include/wasi.hh --- *
 *
 *   The C++ side of os::wasi: WASI preview 1's imports, from wasi-libc's
 *   <wasi/api.h>, under their plain names in namespace os, and the headers of
 *   the POSIX calls wasi-libc has over the preopened directories. Each is a thin
 *   forwarder, so the Kairo side never names a `__wasi_` symbol. Every call
 *   returns the WASI errno (0 on success); results come back through the
 *   pointer arguments.
 *
 *   On preview 2 (wasm32-wasip2) wasi-libc is built over the preview 2
 *   interfaces, sockets included, and has no preview 1 wrappers: the
 *   forwarders call the preview 1 imports themselves, declared as wasi-libc
 *   declares them, and wasm-component-ld adapts those into the component.
 *   <wasi/wasip1.h> is read with __wasip1__ set for its types and values only.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#ifdef __wasi__

#if !defined(__wasip1__) && !defined(__wasip2__)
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

/* the socket headers os_gen harvests (some are preview 2's alone) */
#if __has_include(<netdb.h>)
#include <netdb.h>
#endif
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/uio.h>

#ifdef __wasip2__
/* every libc header is in: none sees __wasip1__ */
#define __wasip1__ 1
#include <wasi/wasip1.h>
#undef __wasip1__

#define KAIRO_WASIP1_IMPORT(name) __attribute__((__import_module__("wasi_snapshot_preview1"), __import_name__(#name)))
extern "C" {
int32_t kairo_wasip1_fd_read(int32_t, int32_t, int32_t, int32_t) KAIRO_WASIP1_IMPORT(fd_read);
int32_t kairo_wasip1_fd_write(int32_t, int32_t, int32_t, int32_t) KAIRO_WASIP1_IMPORT(fd_write);
int32_t kairo_wasip1_fd_close(int32_t) KAIRO_WASIP1_IMPORT(fd_close);
int32_t kairo_wasip1_fd_seek(int32_t, int64_t, int32_t, int32_t) KAIRO_WASIP1_IMPORT(fd_seek);
int32_t kairo_wasip1_path_open(int32_t, int32_t, int32_t, int32_t, int32_t, int64_t, int64_t, int32_t, int32_t)
    KAIRO_WASIP1_IMPORT(path_open);
int32_t kairo_wasip1_clock_time_get(int32_t, int64_t, int32_t) KAIRO_WASIP1_IMPORT(clock_time_get);
int32_t kairo_wasip1_random_get(int32_t, int32_t) KAIRO_WASIP1_IMPORT(random_get);
int32_t kairo_wasip1_poll_oneoff(int32_t, int32_t, int32_t, int32_t) KAIRO_WASIP1_IMPORT(poll_oneoff);
[[noreturn]] void kairo_wasip1_proc_exit(int32_t) KAIRO_WASIP1_IMPORT(proc_exit);
int32_t kairo_wasip1_args_get(int32_t, int32_t) KAIRO_WASIP1_IMPORT(args_get);
int32_t kairo_wasip1_args_sizes_get(int32_t, int32_t) KAIRO_WASIP1_IMPORT(args_sizes_get);
int32_t kairo_wasip1_environ_get(int32_t, int32_t) KAIRO_WASIP1_IMPORT(environ_get);
int32_t kairo_wasip1_environ_sizes_get(int32_t, int32_t) KAIRO_WASIP1_IMPORT(environ_sizes_get);
}
#undef KAIRO_WASIP1_IMPORT
/* a pointer or size as the import takes it: wasm32's 32 bits */
#define KAIRO_P1(x) ((int32_t)(intptr_t)(x))
#endif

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
#ifdef __wasip2__
using addrinfo_s = struct ::addrinfo;
using iovec_s = struct ::iovec;
using nfds_t_alias = ::nfds_t;
using pollfd_s = struct ::pollfd;
using sockaddr_s = struct ::sockaddr;
using sockaddr_storage_s = struct ::sockaddr_storage;
using socklen_t_alias = ::socklen_t;
using timeval_s = struct ::timeval;
#endif

inline wasi_errno wasi_fd_read(int fd, const wasi_iovec *iovs, size_t n, __wasi_size_t *nread) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_fd_read(KAIRO_P1(fd), KAIRO_P1(iovs), KAIRO_P1(n), KAIRO_P1(nread));
#else
    return __wasi_fd_read(fd, iovs, n, nread);
#endif
}
inline wasi_errno wasi_fd_write(int fd, const wasi_ciovec *iovs, size_t n, __wasi_size_t *nwritten) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_fd_write(KAIRO_P1(fd), KAIRO_P1(iovs), KAIRO_P1(n), KAIRO_P1(nwritten));
#else
    return __wasi_fd_write(fd, iovs, n, nwritten);
#endif
}
inline wasi_errno wasi_fd_close(int fd) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_fd_close(KAIRO_P1(fd));
#else
    return __wasi_fd_close(fd);
#endif
}
inline wasi_errno wasi_fd_seek(int fd, int64_t offset, uint8_t whence, uint64_t *newoffset) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_fd_seek(KAIRO_P1(fd), (int64_t)offset, KAIRO_P1(whence), KAIRO_P1(newoffset));
#else
    return __wasi_fd_seek(fd, offset, whence, newoffset);
#endif
}
inline wasi_errno wasi_path_open(int fd, uint32_t dirflags, const char *path, uint16_t oflags,
                                 uint64_t rights_base, uint64_t rights_inheriting, uint16_t fdflags, int *opened) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_path_open(KAIRO_P1(fd), KAIRO_P1(dirflags), KAIRO_P1(path), KAIRO_P1(__builtin_strlen(path)),
                                              KAIRO_P1(oflags), (int64_t)rights_base, (int64_t)rights_inheriting, KAIRO_P1(fdflags), KAIRO_P1(opened));
#else
    return __wasi_path_open(fd, dirflags, path, oflags, rights_base, rights_inheriting, fdflags, opened);
#endif
}
inline wasi_errno wasi_clock_time_get(uint32_t id, uint64_t precision, uint64_t *time) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_clock_time_get(KAIRO_P1(id), (int64_t)precision, KAIRO_P1(time));
#else
    return __wasi_clock_time_get(id, precision, time);
#endif
}
inline wasi_errno wasi_random_get(uint8_t *buf, size_t len) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_random_get(KAIRO_P1(buf), KAIRO_P1(len));
#else
    return __wasi_random_get(buf, len);
#endif
}
inline wasi_errno wasi_poll_oneoff(const wasi_subscription *in, wasi_event *out, size_t nsubscriptions,
                                   __wasi_size_t *nevents) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_poll_oneoff(KAIRO_P1(in), KAIRO_P1(out), KAIRO_P1(nsubscriptions), KAIRO_P1(nevents));
#else
    return __wasi_poll_oneoff(in, out, nsubscriptions, nevents);
#endif
}
[[noreturn]] inline void wasi_proc_exit(uint32_t code) {
#ifdef __wasip2__
    kairo_wasip1_proc_exit(KAIRO_P1(code));
#else
    __wasi_proc_exit(code);
#endif
}
inline wasi_errno wasi_args_get(uint8_t **argv, uint8_t *argv_buf) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_args_get(KAIRO_P1(argv), KAIRO_P1(argv_buf));
#else
    return __wasi_args_get(argv, argv_buf);
#endif
}
inline wasi_errno wasi_args_sizes_get(__wasi_size_t *argc, __wasi_size_t *buf_size) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_args_sizes_get(KAIRO_P1(argc), KAIRO_P1(buf_size));
#else
    return __wasi_args_sizes_get(argc, buf_size);
#endif
}
inline wasi_errno wasi_environ_get(uint8_t **environ_, uint8_t *environ_buf) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_environ_get(KAIRO_P1(environ_), KAIRO_P1(environ_buf));
#else
    return __wasi_environ_get(environ_, environ_buf);
#endif
}
inline wasi_errno wasi_environ_sizes_get(__wasi_size_t *count, __wasi_size_t *buf_size) {
#ifdef __wasip2__
    return (wasi_errno)kairo_wasip1_environ_sizes_get(KAIRO_P1(count), KAIRO_P1(buf_size));
#else
    return __wasi_environ_sizes_get(count, buf_size);
#endif
}

/* errno of the calling thread. wasi-libc's values are the WASI errno codes. */
inline int err() { return errno; }
inline void set_err(int e) { errno = e; }

} // namespace os

#endif /* __wasi__ */
