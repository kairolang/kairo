/* --- The Kairo Project ------------------ Lib/os/include/darwin.hh --- *
 *
 *   The C++ side of os::darwin: libSystem's headers beyond the shared
 *   POSIX set, and the private wait/wake calls no SDK header declares.
 *   Header-only, everything in namespace os.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(__APPLE__)

#include "bsd.hh"

#include <copyfile.h>
#include <crt_externs.h>
#include <mach-o/dyld.h>
#include <sys/clonefile.h>
#include <sys/random.h>

#include "darwin_values.hh"
/* The kernel's address wait/wake (xnu bsd/sys/ulock.h, not shipped in the
 * SDK). libsystem_kernel exports all three (the SDK's
 * usr/lib/system/libsystem_kernel.tbd lists ___ulock_wait, ___ulock_wait2
 * and ___ulock_wake); __ulock_wait/__ulock_wake since macOS 10.12,
 * __ulock_wait2 since macOS 11, the minimum. `timeout` of __ulock_wait is in
 * microseconds, 0 meaning forever; of __ulock_wait2 in nanoseconds. */
extern "C" {
int __ulock_wait(uint32_t operation, void *addr, uint64_t value, uint32_t timeout);
int __ulock_wait2(uint32_t operation, void *addr, uint64_t value, uint64_t timeout, uint64_t value2);
int __ulock_wake(uint32_t operation, void *addr, uint64_t wake_value);
}

namespace os {

/* x86_64 macOS has two struct stat layouts; sys/cdefs.h picks the 64-bit
 * inode one by default and renames fstat, fstatat, readdir and friends to
 * their $INODE64 symbols (sys/stat.h, dirent.h: __DARWIN_INODE64). The
 * Stat and Dirent aliases are that layout only while this holds. arm64 has
 * the one layout and no suffix. */
#if defined(__x86_64__)
static_assert(__DARWIN_64_BIT_INO_T == 1, "64-bit inode struct stat");
#endif

/* The operation word of the ulock calls (xnu bsd/sys/ulock.h): the low byte
 * is the operation, the rest flags. */
constexpr uint32_t ul_compare_and_wait = 1;
constexpr uint32_t ul_compare_and_wait_shared = 3;
constexpr uint32_t ul_compare_and_wait64 = 5;
constexpr uint32_t ul_compare_and_wait64_shared = 6;
constexpr uint32_t ulf_wake_all = 0x00000100;
constexpr uint32_t ulf_wake_thread = 0x00000200;
/* Return -errno instead of setting errno and returning -1. */
constexpr uint32_t ulf_no_errno = 0x01000000;

/* What the program was started with. dyld records both before any
 * initializer runs, so they are readable from a library with no main. */
inline int    ns_get_argc() { return *_NSGetArgc(); }
inline char **ns_get_argv() { return *_NSGetArgv(); }

/* copyfile.h and sys/clonefile.h flags (macros NAME! reads as int; the
 * calls take uint32_t). */
constexpr uint32_t copyfile_all = COPYFILE_ALL;
constexpr uint32_t copyfile_data = COPYFILE_DATA;
constexpr uint32_t clone_nofollow = CLONE_NOFOLLOW;

} // namespace os

#endif
