/* --- The Kairo Project ------------------------------- Lib/rt/defs.h --- *
 *
 *   Macros the runtime headers share, defined once.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */
#pragma once

#ifndef KAIRO_RT_NOEXCEPT
/* Every Kairo function is noexcept, so a call from one into a runtime
 * function that is not gets a landing pad that calls std::terminate, and a
 * C++ declaration must say so too or the two conflict in a TU that has both.
 * Under C (the runtime's own .c files) there is nothing to say. */
#ifdef __cplusplus
#define KAIRO_RT_NOEXCEPT noexcept
#else
#define KAIRO_RT_NOEXCEPT
#endif
#endif

/* bool in a C++ includer, _Bool in the runtime's C files */
#ifdef __cplusplus
#define KAIRO_RT_BOOL bool
#else
#define KAIRO_RT_BOOL _Bool
#endif

#define KAIRO_RT_INL __attribute__((always_inline)) inline

#if defined(__GNUC__) || defined(__clang__)
#define KAIRO_RT_OUT_OF_LINE __attribute__((noinline))
#else
#define KAIRO_RT_OUT_OF_LINE
#endif
