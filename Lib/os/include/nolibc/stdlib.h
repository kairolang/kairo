/* --- The Kairo Project ---------------------- Lib/os/include/stdlib.h --- *
 *
 *   <stdlib.h> for a target with no C library (UEFI, x86 with no OS): the
 *   allocation functions, defined by nolibc_rt.c over StaticHeap, and abort.
 *   On the include path of such a build only.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *ptr, size_t size);
void  free(void *ptr);
int   atexit(void (*fn)(void));
char *getenv(const char *name);
long  strtol(const char *s, char **end, int base);
#ifdef __cplusplus
[[noreturn]] void abort(void) noexcept;
#else
_Noreturn void abort(void);
#endif

#ifdef __cplusplus
}
#endif
