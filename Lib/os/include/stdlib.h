/* --- The Kairo Project ---------------------- Lib/os/include/stdlib.h --- *
 *
 *   <stdlib.h> for a UEFI target, which has no C library: the allocation
 *   functions, defined by uefi_rt.c over the firmware's pool, and abort.
 *   On the include path of a UEFI build only.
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
#ifdef __cplusplus
[[noreturn]] void abort(void) noexcept;
#else
_Noreturn void abort(void);
#endif

#ifdef __cplusplus
}
#endif
