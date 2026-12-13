/* --- The Kairo Project ------------------------ nolibc/pthread.h --- *
 *
 *   The part of POSIX threads a C library on a target with no OS can give
 *   over the os layer's threads (thread_rt.c): mutexes, which block in the
 *   scheduler when contended, and thread-specific keys, whose destructors
 *   run when a thread ends. Threads themselves are created through
 *   sys::osthread; pthread_create and the rest are not declared, so a call
 *   to one is a compile error.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

#if defined(__kairo_env_code16__) && !defined(__KAIRO_SYSTEM_STATIC_HEAP__)
#error "pthread.h: 16-bit code built --freestanding has no threads"
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* 0 unlocked, 1 locked, 2 locked with waiters */
typedef struct {
    unsigned int word;
} pthread_mutex_t;
typedef struct {
    int unused;
} pthread_mutexattr_t;
typedef unsigned int pthread_key_t;

#define PTHREAD_MUTEX_INITIALIZER   {0}
#define PTHREAD_KEYS_MAX            128
#define PTHREAD_DESTRUCTOR_ITERATIONS 4

int   pthread_mutex_init(pthread_mutex_t *m, const pthread_mutexattr_t *a);
int   pthread_mutex_destroy(pthread_mutex_t *m);
int   pthread_mutex_lock(pthread_mutex_t *m);
int   pthread_mutex_trylock(pthread_mutex_t *m);
int   pthread_mutex_unlock(pthread_mutex_t *m);
int   pthread_key_create(pthread_key_t *key, void (*dtor)(void *));
int   pthread_key_delete(pthread_key_t key);
void *pthread_getspecific(pthread_key_t key);
int   pthread_setspecific(pthread_key_t key, const void *value);

#ifdef __cplusplus
}
#endif
