/* --- The Kairo Project ------------------------------- Lib/std/write.h --- *
 *
 *   write(2) for std/io.k. An ffi import names one header, so the C
 *   preprocessor picks the per-target header here.
 *   On Windows write comes from the UCRT's <io.h> (via oldnames.lib, which
 *   every windows-msvc sysroot links) and takes an unsigned int count;
 *   io.k's caller casts to u32 for that reason.
 *
 *   kstd_flush_stdio is io.k's flush: fflush(NULL) drains every C stdio
 *   stream so its bytes order against write(2). A wrapper because the NULL
 *   is the point, and Kairo has no null pointer to pass.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

/* A target with no C library (UEFI, BIOS, freestanding) has no stdio.h or unistd.h, and io.k
 * writes there through sys, so this header declares nothing. The condition is io.k's HOSTED. */
#if defined(__unix__) || defined(_WIN32) || defined(__APPLE__) || defined(__wasi__)
#include <stdio.h>

#ifdef _WIN32
#include <io.h>
#else
#include <unistd.h>
#endif

static inline void kstd_flush_stdio(void) { (void)fflush(NULL); }
#endif
