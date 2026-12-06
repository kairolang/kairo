/* --- The Kairo Project ------------------- Lib/os/include/bsd.hh --- *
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

#if defined(__APPLE__) || defined(__FreeBSD__) || defined(__NetBSD__)

#include "posix.hh"

// sys/event.h and sys/sysctl.h use sys/types.h's typedefs without including it.
#include <sys/event.h>
#include <sys/sysctl.h>

namespace os {

using kevent_t = struct ::kevent;

/* The BSD terminal ioctls (Linux spells them TCGETS/TCSETS). Each is an
 * _IOR/_IOW expansion over a struct size, which NAME! cannot read. */
constexpr unsigned long tiocgeta = TIOCGETA;
constexpr unsigned long tiocseta = TIOCSETA;
constexpr unsigned long tiocsetaw = TIOCSETAW;

} // namespace os

#endif
