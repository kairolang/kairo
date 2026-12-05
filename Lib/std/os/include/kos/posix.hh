/* --- The Kairo Project ------------------- Lib/std/os/include/kos/posix.hh --- *
 *
 *   The C++ side shared by std::os::posix, darwin, freebsd and netbsd: the
 *   libc headers all three carry, the ioctl numbers as constants, and the
 *   function-like macros as functions. Header-only, everything in namespace
 *   kos. Each OS shim (darwin.hh, freebsd.hh, netbsd.hh) includes this one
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

#if defined(__APPLE__) || defined(__FreeBSD__) || defined(__NetBSD__)

#include "common.hh"

// sys/types.h first: the BSD sys/event.h and sys/sysctl.h use its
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
#include <sys/event.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

namespace kos {

/* The wrappers pass offsets as i64 and sizes as usize: off_t is 64-bit on
 * every target of the three, 32-bit ones included. */
static_assert(sizeof(off_t) == 8, "off_t is 64-bit");
static_assert(sizeof(size_t) == sizeof(void *), "size_t is pointer-wide");

/* libc names that are a struct and a function at once: Kairo reaches the
 * struct through these. */
using sigaction_t = struct ::sigaction;
using stat_t = struct ::stat;
using kevent_t = struct ::kevent;

/* ---------------------------------------------------------------------------
 * ioctl numbers, as the `unsigned long` request ioctl() takes. Every one is
 * an _IOR/_IOW/_IO expansion over a struct size, which NAME! cannot read.
 * ------------------------------------------------------------------------ */

constexpr unsigned long tiocgeta = TIOCGETA;
constexpr unsigned long tiocseta = TIOCSETA;
constexpr unsigned long tiocsetaw = TIOCSETAW;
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

/* RTLD_DEFAULT and RTLD_NEXT are pointer casts. */
inline void *rtld_default() { return RTLD_DEFAULT; }
inline void *rtld_next() { return RTLD_NEXT; }

} // namespace kos

#endif
