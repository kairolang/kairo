/* --- The Kairo Project ------------------------ Lib/os/include/thread.hh --- *
 *
 *   The C side of os::arch::thread: the scheduler of a target whose os layer
 *   supplies the runtime (thread_rt.c). Declarations only; the definitions
 *   are linked wherever the os layer's runtime is.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#include <stddef.h>

/* os_x86_measure_hz, for x86 with no scheduler */
#include "x86_hz.h"

extern "C" {
void              *os_thread_create(void (*entry)(void *), void *arg, size_t        stack) noexcept;
void               os_thread_join(void *thread) noexcept;
void               os_thread_detach(void *thread) noexcept;
unsigned long long os_thread_id(void) noexcept;
void               os_thread_yield(void) noexcept;
void               os_thread_set_name(const unsigned char *name, size_t        len) noexcept;
size_t             os_thread_min_stack(void) noexcept;
void               os_thread_sleep_ns(unsigned long long ns) noexcept;
int                os_thread_wait(const unsigned int *addr, unsigned int expected, unsigned long long timeout_ns,
                                  int has_timeout) noexcept;
void               os_thread_wake(const unsigned int *addr, int all) noexcept;
int                os_thread_started(void) noexcept;
int                os_thread_shadow_stack(void) noexcept;
int                os_crash_mine(void) noexcept;
unsigned long long os_thread_measure_hz(void) noexcept;
void               os_thread_set_counter_hz(unsigned long long hz) noexcept;
}
