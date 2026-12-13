/* --- The Kairo Project ---------------------------- Lib/rt/heap_lock.h --- */
/*
 *   The one lock around StaticHeap (Lib/builtin/base/static_heap.k) where
 *   the os layer's scheduler runs threads (UEFI, x86 with no OS): StaticHeap
 *   is single-threaded. A mutex of nolibc/pthread.h, which blocks in the
 *   scheduler, kept for good by a crash's owner (kairo_rt_heap_crash_keep).
 *   Included by the one file that serves the heap on the target:
 *   rt/mimalloc_prim.h, where mimalloc takes its pages from StaticHeap, and
 *   the os layer's nolibc_rt.c in 16-bit code, whose heap StaticHeap is.
 *   There the three entry points below are the `_run` halves of the ones
 *   thread_rt.c defines: they are linked only into a program that starts a
 *   thread, and before that nothing else can hold the lock.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */

#pragma once

#include <pthread.h>
#include <stdint.h>

int      os_crash_mine(void);
void     os_thread_yield(void);
uint64_t os_thread_clock_ms(void);

#if defined(__kairo_env_code16__)
#define KAIRO_RT_HEAP_FN(f) f##_run
#else
#define KAIRO_RT_HEAP_FN(f) f
#endif

static pthread_mutex_t kairo_rt_heap_lock = PTHREAD_MUTEX_INITIALIZER;
static int             kairo_rt_heap_kept; /* a crash's owner has the lock for good */

/* The crash gate's winner (nolibc_rt.c), before the other threads stop:
 * the lock's holder may be one of them, and the report or a handler may
 * need memory. Tries for up to 10 ms, so a holder on another core finishes,
 * then keeps the lock whether it got it or not: from here the lock is a
 * no-op for the owner and blocks every other thread for good. Interrupts
 * off; no clock yet (no scheduler) is one try. */
void KAIRO_RT_HEAP_FN(kairo_rt_heap_crash_keep)(void) {
    uint64_t t0 = os_thread_clock_ms();
    while (pthread_mutex_trylock(&kairo_rt_heap_lock) != 0) {
        uint64_t t = os_thread_clock_ms();
        if (t == 0 || t - t0 >= 10) {
            break;
        }
    }
    __atomic_store_n(&kairo_rt_heap_kept, 1, __ATOMIC_RELEASE);
}

static int kairo_rt_heap_owner(void) { return __atomic_load_n(&kairo_rt_heap_kept, __ATOMIC_ACQUIRE) && os_crash_mine(); }

void KAIRO_RT_HEAP_FN(kairo_rt_heap_take)(void) {
    if (!kairo_rt_heap_owner()) {
        pthread_mutex_lock(&kairo_rt_heap_lock);
        /* got it after the owner's keep (which may have timed out on a holder
         * that has since let go): never touch the heap, the owner may be in it */
        while (__atomic_load_n(&kairo_rt_heap_kept, __ATOMIC_ACQUIRE)) {
            os_thread_yield();
        }
    }
}

void KAIRO_RT_HEAP_FN(kairo_rt_heap_give)(void) {
    if (!kairo_rt_heap_owner()) {
        pthread_mutex_unlock(&kairo_rt_heap_lock);
    }
}
