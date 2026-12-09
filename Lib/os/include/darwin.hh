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

/* The path the open file `fd` names now, into `buffer` (MAXPATHLEN bytes);
 * 0, or -1 with errno. fcntl's third argument is variadic, which a binding
 * cannot pass a pointer through. */
inline int fcntl_getpath(int fd, char *buffer) { return ::fcntl(fd, F_GETPATH, buffer); }

/* FSEvents' stream and event flags (FSEvents.h), for os::darwin::fsevents,
 * whose header holds the stream calls. */
/* FSEventStreamCreateFlags */
constexpr uint32_t fse_create_use_cf_types = 0x00000001;
constexpr uint32_t fse_create_no_defer = 0x00000002;
constexpr uint32_t fse_create_watch_root = 0x00000004;
constexpr uint32_t fse_create_file_events = 0x00000010;
constexpr uint32_t fse_create_use_extended_data = 0x00000040;

/* FSEventStreamEventFlags */
constexpr uint32_t fse_must_scan_sub_dirs = 0x00000001;
constexpr uint32_t fse_user_dropped = 0x00000002;
constexpr uint32_t fse_kernel_dropped = 0x00000004;
constexpr uint32_t fse_event_ids_wrapped = 0x00000008;
constexpr uint32_t fse_history_done = 0x00000010;
constexpr uint32_t fse_root_changed = 0x00000020;
constexpr uint32_t fse_mount = 0x00000040;
constexpr uint32_t fse_unmount = 0x00000080;
constexpr uint32_t fse_item_created = 0x00000100;
constexpr uint32_t fse_item_removed = 0x00000200;
constexpr uint32_t fse_item_inode_meta_mod = 0x00000400;
constexpr uint32_t fse_item_renamed = 0x00000800;
constexpr uint32_t fse_item_modified = 0x00001000;
constexpr uint32_t fse_item_finder_info_mod = 0x00002000;
constexpr uint32_t fse_item_change_owner = 0x00004000;
constexpr uint32_t fse_item_xattr_mod = 0x00008000;
constexpr uint32_t fse_item_is_file = 0x00010000;
constexpr uint32_t fse_item_is_dir = 0x00020000;
constexpr uint32_t fse_item_is_symlink = 0x00040000;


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
