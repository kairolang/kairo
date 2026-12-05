/* --- The Kairo Project ------------------ Lib/std/os/include/kos/common.hh --- *
 *
 *   The pieces of std::os every OS shares: errno, and the C library's
 *   pointer sentinels. Header-only C++, everything in namespace kos.
 *
 *   errno is a macro that expands to a call (`*__errno_location()` and
 *   friends), so NAME! cannot read it; err()/set_err() are the one place
 *   that knows which call each libc uses.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#include <errno.h>

#if !defined(_WIN32)
#include <signal.h>
#include <sys/mman.h>
#endif

namespace kos {

/* errno of the calling thread. The accessor differs per libc and none of
 * them is a macro Kairo can name: glibc and musl export __errno_location,
 * Darwin and FreeBSD __error, NetBSD __errno, the MS CRT _errno. */
inline int err() {
#if defined(__linux__)
    return *__errno_location();
#elif defined(__APPLE__) || defined(__FreeBSD__)
    return *__error();
#elif defined(__NetBSD__)
    return *__errno();
#elif defined(_WIN32)
    return *_errno();
#else
    return errno;
#endif
}

inline void set_err(int e) {
#if defined(__linux__)
    *__errno_location() = e;
#elif defined(__APPLE__) || defined(__FreeBSD__)
    *__error() = e;
#elif defined(__NetBSD__)
    *__errno() = e;
#elif defined(_WIN32)
    *_errno() = e;
#else
    errno = e;
#endif
}

#if !defined(_WIN32)
/* The libc sentinels are casts of integers to pointers, so no C++ constant
 * expression can hold them and NAME! refuses them; each is a function that
 * returns the header's own spelling. */
inline void *map_failed() { return MAP_FAILED; }

/* A Kairo `unsafe fn(i32)` is a noexcept function pointer and a plain C one
 * does not convert to it, so the handler type is spelled noexcept. The
 * sentinels are integers in pointer form, compared and never called. */
using sighandler = void (*)(int) noexcept;
inline sighandler sig_dfl() { return reinterpret_cast<sighandler>(SIG_DFL); }
inline sighandler sig_ign() { return reinterpret_cast<sighandler>(SIG_IGN); }
inline sighandler sig_err() { return reinterpret_cast<sighandler>(SIG_ERR); }
#endif

} // namespace kos
