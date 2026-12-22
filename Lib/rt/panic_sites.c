/* --- The Kairo Project -------------------------- Lib/rt/panic_sites.c --- */
/*
 *   The panic site tables of every loaded link unit: a program's and each
 *   Kairo shared library's. A panic result carries a site id, and these
 *   tables say which file, line and column the id names.
 *
 *   A link unit has one table, hidden in it: the bounds of its site records,
 *   with next and state zero. The unit registers it when it is loaded and
 *   unregisters it when it is unloaded. One list holds the tables and one
 *   lock covers every read and write of it. dlclose unmaps a table and its
 *   records as soon as the unit's destructor returns, so unregister waits for
 *   a walk in progress, and nothing walks outside the lock.
 *
 *   Outside PE the four functions are weak and default-visible, so the
 *   dynamic linker binds every link unit that shares a symbol scope to one
 *   copy, and so to one list and one lock. A Windows DLL has its own.
 *
 *   The compiler declares what a Kairo object calls, so there is no public
 *   header.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */

#include "text_impl.h"

/* The lock. There is none where the program has one thread: no OS and no os
 * scheduler, and wasm without threads. */
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
/* the os layer's scheduler runs threads: nolibc's mutex, and no fork */
#include <pthread.h>
#define KAIRO_RT_SITES_PTHREAD_
#elif !__STDC_HOSTED__ || (defined(__wasm__) && !defined(_REENTRANT))
#elif defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#define KAIRO_RT_SITES_SRWLOCK_
#elif defined(__unix__) || defined(__APPLE__) || defined(__wasm__)
#include <pthread.h>
#define KAIRO_RT_SITES_PTHREAD_
#if !defined(__wasm__)
#define KAIRO_RT_SITES_FORK_
#endif
#endif

#if defined(KAIRO_RT_SITES_SRWLOCK_)

static SRWLOCK kairo_rt_sites_mutex = SRWLOCK_INIT;

static void kairo_rt_sites_lock(void) { AcquireSRWLockExclusive(&kairo_rt_sites_mutex); }
static void kairo_rt_sites_unlock(void) { ReleaseSRWLockExclusive(&kairo_rt_sites_mutex); }

#elif defined(KAIRO_RT_SITES_PTHREAD_)

static pthread_mutex_t kairo_rt_sites_mutex = PTHREAD_MUTEX_INITIALIZER;

#if defined(KAIRO_RT_SITES_FORK_)
/* a child forked while another thread held the lock gets only the forking
 * thread, so no holder. The list is whole in it: every change is one pointer
 * store */
static void kairo_rt_sites_fork_child(void) { (void)pthread_mutex_init(&kairo_rt_sites_mutex, 0); }
static void kairo_rt_sites_hook(void) { (void)pthread_atfork(0, 0, kairo_rt_sites_fork_child); }
#endif

static void kairo_rt_sites_lock(void) {
#if defined(KAIRO_RT_SITES_FORK_)
    /* on first use, not in a constructor: only the copy the process is bound
     * to leaves a handler behind */
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    (void)pthread_once(&once, kairo_rt_sites_hook);
#endif
    (void)pthread_mutex_lock(&kairo_rt_sites_mutex);
}

static void kairo_rt_sites_unlock(void) { (void)pthread_mutex_unlock(&kairo_rt_sites_mutex); }

#else

static void kairo_rt_sites_lock(void) {}
static void kairo_rt_sites_unlock(void) {}

#endif

typedef __UINT32_TYPE__ kairo_rt_u32;

/* the emitted __kairo_panic_site record */
typedef struct kairo_rt_site {
    kairo_rt_u32 id; /* 0 is no site */
    kairo_rt_u32 line;
    kairo_rt_u32 col;
    const char  *file;
} kairo_rt_site;

/* one link unit's records, first up to last */
typedef struct kairo_rt_site_table {
    const kairo_rt_site        *first;
    const kairo_rt_site        *last;
    struct kairo_rt_site_table *next;
    int                         state;
} kairo_rt_site_table;

enum { KAIRO_RT_SITES_NEW = 0, KAIRO_RT_SITES_SEEN = 1, KAIRO_RT_SITES_REMOVED = 2 };

static kairo_rt_site_table *kairo_rt_sites_head;

/* Under the lock. An empty table stays off the list, a removed one stays off
 * it (a static destructor may look a site up after its unit's destructor
 * ran), and of two tables over the same records only the first is listed. */
static void kairo_rt_sites_add(kairo_rt_site_table *own) {
    if (own->first == own->last || own->state != KAIRO_RT_SITES_NEW) {
        return;
    }

    const kairo_rt_site_table *g = kairo_rt_sites_head;
    while (g && g->first != own->first) {
        g = g->next;
    }

    if (!g) {
        own->next           = kairo_rt_sites_head;
        kairo_rt_sites_head = own;
    }

    own->state = KAIRO_RT_SITES_SEEN;
}

/* PE binds no symbol across images, and lld-link takes no lazy object for a
 * weak definition, so there they are strong */
#if defined(_WIN32) || defined(__UEFI__)
#define KAIRO_RT_SITES_API
#else
#define KAIRO_RT_SITES_API __attribute__((weak, visibility("default")))
#endif

KAIRO_RT_SITES_API void kairo_rt_sites_register(kairo_rt_site_table *own) {
    kairo_rt_sites_lock();
    kairo_rt_sites_add(own);
    kairo_rt_sites_unlock();
}

KAIRO_RT_SITES_API void kairo_rt_sites_unregister(kairo_rt_site_table *own) {
    kairo_rt_sites_lock();
    for (kairo_rt_site_table **p = &kairo_rt_sites_head; *p; p = &(*p)->next) {
        if (*p == own) {
            *p = own->next;
            break;
        }
    }

    own->state = KAIRO_RT_SITES_REMOVED;
    kairo_rt_sites_unlock();
}

/* The first record with the id, copied to *out, which is left alone when
 * there is none. The file name it points at lives as long as the library
 * that holds it. own is added first here and in text: a C++ static
 * initializer may run before its unit's constructor, and a freestanding
 * image runs none. */
KAIRO_RT_SITES_API _Bool kairo_rt_sites_find(kairo_rt_site_table *own, kairo_rt_u32 id, kairo_rt_site *out) {
    _Bool found = 0;
    kairo_rt_sites_lock();
    kairo_rt_sites_add(own);
    for (const kairo_rt_site_table *g = kairo_rt_sites_head; g && id != 0 && !found; g = g->next) {
        for (const kairo_rt_site *r = g->first; r != g->last; ++r) {
            if (r->id == id) {
                *out  = *r;
                found = 1;
                break;
            }
        }
    }

    kairo_rt_sites_unlock();
    return found;
}

/* Under the lock: r repeats a record ahead of it on the list, equal in all
 * four fields (a kcc include writes a site into every TU that includes it). */
static _Bool kairo_rt_sites_repeat(const kairo_rt_site *r) {
    for (const kairo_rt_site_table *g = kairo_rt_sites_head; g; g = g->next) {
        for (const kairo_rt_site *q = g->first; q != g->last; ++q) {
            if (q == r) {
                return 0;
            }

            if (q->id == r->id && q->line == r->line && q->col == r->col) {
                const char *x = q->file;
                const char *y = r->file;
                while (*x && *x == *y) {
                    ++x;
                    ++y;
                }

                if (*x == *y) {
                    return 1;
                }
            }
        }
    }

    return 0;
}

/* " at file:line:col" for the first record with the id and " | file:line:col"
 * for each further one. Returns the whole length and writes at most cap bytes,
 * with no terminator. A library loaded or unloaded between two calls changes
 * the answer, so a caller that sized with cap 0 ends its text at the smaller
 * of cap and what the writing call returned. */
KAIRO_RT_SITES_API kairo_rt_size kairo_rt_sites_text(kairo_rt_site_table *own, kairo_rt_u32 id, char *out,
                                                     kairo_rt_size cap) {
    kairo_rt_size n   = 0;
    const char   *sep = " at ";
    kairo_rt_sites_lock();
    kairo_rt_sites_add(own);
    for (const kairo_rt_site_table *g = kairo_rt_sites_head; g && id != 0; g = g->next) {
        for (const kairo_rt_site *r = g->first; r != g->last; ++r) {
            if (r->id != id || kairo_rt_sites_repeat(r)) {
                continue;
            }

            n   = kairo_rt_text_str_(out, cap, n, sep);
            sep = " | ";
            n   = kairo_rt_text_str_(out, cap, n, r->file);
            n   = kairo_rt_text_str_(out, cap, n, ":");
            n   = kairo_rt_text_num_(out, cap, n, r->line);
            n   = kairo_rt_text_str_(out, cap, n, ":");
            n   = kairo_rt_text_num_(out, cap, n, r->col);
        }
    }

    kairo_rt_sites_unlock();
    return n;
}
