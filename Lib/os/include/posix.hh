/* --- The Kairo Project ------------------- Lib/os/include/posix.hh --- *
 *
 *   The C++ side shared by os::posix, darwin, freebsd and netbsd: the
 *   libc headers all three carry, the ioctl numbers as constants, and the
 *   function-like macros as functions. Header-only, everything in namespace
 *   os. Each OS shim (darwin.hh, freebsd.hh, netbsd.hh) includes this one
 *   and adds its own headers and declarations.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(__linux__) || defined(__APPLE__) || defined(__FreeBSD__) || defined(__NetBSD__)

/* No _FILE_OFFSET_BITS: it would change struct stat and off_t in a user's own
 * libc headers. 32-bit glibc gets its 64-bit offsets through the *64 names
 * below, which this macro exposes. */
#if defined(__GLIBC__) || defined(__linux__)
#ifndef _LARGEFILE64_SOURCE
#define _LARGEFILE64_SOURCE 1
#endif
#endif

#include "common.hh"

// sys/types.h first: other BSD headers use its
// typedefs without including it.
#include <sys/types.h>

#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <grp.h>
#include <pwd.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <crt_externs.h>
#else
/* POSIX leaves the declaration to the program; glibc and musl only make it
 * under _GNU_SOURCE. */
extern "C" char **environ;
#endif

#include "posix_values.hh"
#include "start_record.hh"
namespace os {

/* One inotify record of a read, the same on Linux (include/uapi/linux/inotify.h)
 * and FreeBSD 15 (sys/inotify.h): this head, then `len` bytes of name padded
 * with zero bytes, so records follow each other at 16 + len. */
struct inotify_event_head {
    int wd;
    unsigned mask;
    unsigned cookie;
    unsigned len;
};
static_assert(sizeof(inotify_event_head) == 16, "inotify_event_head size");

/* The wrappers pass offsets as i64 and sizes as usize: the offset type they
 * bind is 64-bit on every member target, 32-bit ones included (off64_t on
 * glibc, off_t elsewhere). */
#if defined(__GLIBC__)
static_assert(sizeof(off64_t) == 8, "off64_t is 64-bit");
#else
static_assert(sizeof(off_t) == 8, "off_t is 64-bit");
#endif
static_assert(sizeof(size_t) == sizeof(void *), "size_t is pointer-wide");

/* libc types Kairo names through os, not at file scope. musl declares many
 * of them in bits/alltypes.h behind a __DEFINED_ guard, so in the shared
 * header set the copy that counts is the one the first ffi-imported header
 * reaches; when that is another module's header the type is outside this
 * header's view and `c::name` is R025E. An alias declared here is always in
 * view. */
using DIR_alias = ::DIR;
using addrinfo_s = struct ::addrinfo;
using clockid_t_alias = ::clockid_t;
using cmsghdr_s = struct ::cmsghdr;
using dirent_s = struct ::dirent;
using gid_t_alias = ::gid_t;
using iovec_s = struct ::iovec;
using linger_s = struct ::linger;
using mode_t_alias = ::mode_t;
using msghdr_s = struct ::msghdr;
using nfds_t_alias = ::nfds_t;
using pid_t_alias = ::pid_t;
using pollfd_s = struct ::pollfd;
using posix_spawn_file_actions_t_alias = ::posix_spawn_file_actions_t;
using posix_spawnattr_t_alias = ::posix_spawnattr_t;
using pthread_attr_t_alias = ::pthread_attr_t;
using pthread_t_alias = ::pthread_t;
using sigset_t_alias = ::sigset_t;
using sockaddr_s = struct ::sockaddr;
using sockaddr_in_s = struct ::sockaddr_in;
using sockaddr_in6_s = struct ::sockaddr_in6;
using sockaddr_storage_s = struct ::sockaddr_storage;
using sockaddr_un_s = struct ::sockaddr_un;
using socklen_t_alias = ::socklen_t;
using stack_t_alias = ::stack_t;
using tcflag_t_alias = ::tcflag_t;
using termios_s = struct ::termios;
using group_s = struct ::group;
using passwd_s = struct ::passwd;
using timeval_s = struct ::timeval;
using timespec_s = struct ::timespec;
using uid_t_alias = ::uid_t;
using utsname_s = struct ::utsname;
using winsize_s = struct ::winsize;

/* libc names that are a struct and a function at once: Kairo reaches the
 * struct through these. */
using sigaction_t = struct ::sigaction;
/* sa_handler is a macro over a union member in every libc here, so Kairo
 * cannot name it. linux.hh defines the same function for Linux. */
#if !defined(__linux__)
inline void sigaction_set_handler(sigaction_t *a, sighandler h) { a->sa_handler = h; }
#endif
inline sighandler sigaction_handler(const sigaction_t *a) { return reinterpret_cast<sighandler>(a->sa_handler); }

/* The process environment as execve takes it. A shared library on macOS
 * cannot link `environ`: _NSGetEnviron is the way there. */
#if defined(__APPLE__)
inline char **environ_block() { return *_NSGetEnviron(); }
#else
inline char **environ_block() { return ::environ; }
#endif
/* Fills a timespec from 64-bit seconds and nanoseconds; false when the
 * seconds do not fit the target's time_t (32 bits on glibc's 32-bit ABIs). */
inline bool timespec_set(timespec_s *t, long long sec, long long nsec) {
    t->tv_sec = static_cast<time_t>(sec);
    t->tv_nsec = static_cast<long>(nsec);
    return static_cast<long long>(t->tv_sec) == sec;
}

/* The descriptor limit and its kin. glibc's 32-bit rlimit has 32-bit
 * fields, which hold any limit a program meets in practice. */
using rlimit_s = struct ::rlimit;
inline int getrlimit(int resource, rlimit_s *rl) { return ::getrlimit(resource, rl); }
#if defined(__GLIBC__) && __WORDSIZE == 32
using stat_t = struct ::stat64;
inline void *mmap(void *a, size_t l, int p, int f, int fd, long long o) { return ::mmap64(a, l, p, f, fd, o); }
inline int fstat(int fd, stat_t *st) { return ::fstat64(fd, st); }
inline int fstatat(int dfd, const char *p, stat_t *st, int fl) { return ::fstatat64(dfd, p, st, fl); }
#else
using stat_t = struct ::stat;
inline void *mmap(void *a, size_t l, int p, int f, int fd, long long o) { return ::mmap(a, l, p, f, fd, o); }
inline int fstat(int fd, stat_t *st) { return ::fstat(fd, st); }
inline int fstatat(int dfd, const char *p, stat_t *st, int fl) { return ::fstatat(dfd, p, st, fl); }
#endif

/* ---------------------------------------------------------------------------
 * ioctl numbers, as the `unsigned long` request ioctl() takes. Every one is
 * an _IOR/_IOW/_IO expansion over a struct size, which NAME! cannot read.
 * ------------------------------------------------------------------------ */

constexpr unsigned long tiocgwinsz = TIOCGWINSZ;
constexpr unsigned long fionbio = FIONBIO;
constexpr unsigned long fionread = FIONREAD;
constexpr unsigned long fioclex = FIOCLEX;

/* NetBSD spells these __IPADDR(x), a function-like macro (netinet/in.h). */
constexpr uint32_t inaddr_any = INADDR_ANY;
constexpr uint32_t inaddr_loopback = INADDR_LOOPBACK;
constexpr uint32_t inaddr_broadcast = INADDR_BROADCAST;
constexpr uint32_t inaddr_none = INADDR_NONE;

/* ---------------------------------------------------------------------------
 * Function-like macros, as functions. NAME! reads object-like macros only.
 * ------------------------------------------------------------------------ */

inline bool wifexited(int s) { return WIFEXITED(s); }
inline int wexitstatus(int s) { return WEXITSTATUS(s); }
inline bool wifsignaled(int s) { return WIFSIGNALED(s); }
inline int wtermsig(int s) { return WTERMSIG(s); }
inline bool wifstopped(int s) { return WIFSTOPPED(s); }
inline int wstopsig(int s) { return WSTOPSIG(s); }

inline struct cmsghdr *cmsg_firsthdr(struct msghdr *m) { return CMSG_FIRSTHDR(m); }
inline struct cmsghdr *cmsg_nxthdr(struct msghdr *m, struct cmsghdr *c) { return CMSG_NXTHDR(m, c); }
inline unsigned char *cmsg_data(struct cmsghdr *c) { return CMSG_DATA(c); }
inline size_t cmsg_space(size_t n) { return CMSG_SPACE(n); }
inline size_t cmsg_len(size_t n) { return CMSG_LEN(n); }

/* macOS and NetBSD define these as macros over the functions (signal.h,
 * sys/signal.h, dirent.h), and a macro shadows the function at the call,
 * so each is reached through a name of its own. */
inline int sigset_empty(sigset_t *s) { return sigemptyset(s); }
inline int sigset_fill(sigset_t *s) { return sigfillset(s); }
inline int sigset_add(sigset_t *s, int sig) { return sigaddset(s, sig); }
inline int sigset_del(sigset_t *s, int sig) { return sigdelset(s, sig); }
inline int sigset_has(const sigset_t *s, int sig) { return sigismember(s, sig); }
inline int dir_fd(DIR *d) { return dirfd(d); }

/* The offset calls by their 64-bit names on glibc (musl's are always 64-bit). A libc header parsed before
 * this one (std's) leaves glibc's 32-bit arches with the 32-bit declarations,
 * whatever _FILE_OFFSET_BITS says here. */
#if defined(__GLIBC__)
inline ssize_t pread_off(int fd, void *buf, size_t len, long long off) { return pread64(fd, buf, len, off); }
inline ssize_t pwrite_off(int fd, const void *buf, size_t len, long long off) { return pwrite64(fd, buf, len, off); }
inline long long lseek_off(int fd, long long off, int whence) { return lseek64(fd, off, whence); }
inline int ftruncate_off(int fd, long long len) { return ftruncate64(fd, len); }
#else
inline ssize_t pread_off(int fd, void *buf, size_t len, long long off) { return pread(fd, buf, len, off); }
inline ssize_t pwrite_off(int fd, const void *buf, size_t len, long long off) { return pwrite(fd, buf, len, off); }
inline long long lseek_off(int fd, long long off, int whence) { return lseek(fd, off, whence); }
inline int ftruncate_off(int fd, long long len) { return ftruncate(fd, len); }
#endif

/* ioctl's request is unsigned long on glibc and the BSDs and int on musl. */
inline int ioctl_ptr(int fd, unsigned long long request, void *arg) { return ioctl(fd, request, arg); }

/* RTLD_DEFAULT and RTLD_NEXT are pointer casts. */
inline void *rtld_default() { return RTLD_DEFAULT; }
inline void *rtld_next() { return RTLD_NEXT; }

/* What the program's entry recorded before any global initializer ran
 * (start_record.hh): argc and argv as the OS passed them. 0 and null in a
 * library loaded into a program that is not Kairo's. */
inline int start_arg_count() { return start_argc; }
inline char **start_arg_values() { return start_argv; }

} // namespace os

#endif
