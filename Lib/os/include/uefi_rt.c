/* --- The Kairo Project ---------------------- Lib/os/include/uefi_rt.c --- *
 *
 *   The runtime of a UEFI image: what the builtin library and the backend
 *   expect of a C library and of Lib/rt, over firmware.
 *
 *     memory functions   memcpy, memmove, memset, memcmp, strlen. The backend
 *                        calls them on its own (a struct copy is a memcpy).
 *     heap               the entry points the builtin library's System
 *                        allocator calls, and malloc and friends, over the
 *                        boot services pool (AllocatePool / FreePool). Every
 *                        block has a two-word header in front of it: the
 *                        pool pointer and the size. After ExitBootServices
 *                        the pool is gone and an allocation returns null,
 *                        which the library reports as out of memory.
 *     crash              the message goes to the console (ConOut), then the
 *                        image exits with EFI_ABORTED. With no console or no
 *                        boot services left, it traps.
 *
 *   The system table comes from uefi_start.c. The firmware interface types
 *   come from the sysroot's <Uefi.h>; built without it, the heap is empty
 *   and a crash traps.
 *
 *   Compiled unoptimized, so no loop below is turned back into the call it
 *   implements.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>

#if __has_include(<Uefi.h>)
#include <Uefi.h>
#define OS_UEFI_FIRMWARE 1
#endif

#pragma clang optimize off

void *os_uefi_image;
void *os_uefi_system_table;

/* --- memory functions ---------------------------------------------------- */

void *memcpy(void *dst, const void *src, size_t n) {
    unsigned char       *d = dst;
    const unsigned char *s = src;
    while (n--) {
        *d++ = *s++;
    }
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    unsigned char       *d = dst;
    const unsigned char *s = src;
    if (d < s) {
        while (n--) {
            *d++ = *s++;
        }
    } else {
        while (n--) {
            d[n] = s[n];
        }
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    unsigned char *d = dst;
    while (n--) {
        *d++ = (unsigned char)c;
    }
    return dst;
}

int memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *x = a;
    const unsigned char *y = b;
    for (; n--; ++x, ++y) {
        if (*x != *y) {
            return *x < *y ? -1 : 1;
        }
    }
    return 0;
}

size_t strlen(const char *s) {
    size_t n = 0;
    while (s[n]) {
        ++n;
    }
    return n;
}

/* --- heap ---------------------------------------------------------------- */

typedef struct {
    void  *pool; /* what AllocatePool returned */
    size_t size; /* the caller's size */
} os_uefi_block;

static void *os_uefi_alloc(size_t size, size_t align, int zeroed) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    /* the header needs two words, and the pool aligns to 8 only */
    if (align < 2 * sizeof(void *)) {
        align = 2 * sizeof(void *);
    }
    if (!st || !st->BootServices || size > (size_t)-1 - align - sizeof(os_uefi_block)) {
        return 0;
    }
    void *pool = 0;
    if (st->BootServices->AllocatePool(EfiLoaderData, size + align + sizeof(os_uefi_block), &pool) != EFI_SUCCESS
        || !pool) {
        return 0;
    }
    size_t         at = ((size_t)pool + sizeof(os_uefi_block) + align - 1) & ~(align - 1);
    os_uefi_block *b  = (os_uefi_block *)at - 1;
    b->pool = pool;
    b->size = size;
    if (zeroed) {
        memset((void *)at, 0, size);
    }
    return (void *)at;
#else
    (void)size;
    (void)align;
    (void)zeroed;
    return 0;
#endif
}

static void os_uefi_free(void *p) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (p && st && st->BootServices) {
        st->BootServices->FreePool(((os_uefi_block *)p - 1)->pool);
    }
#else
    (void)p;
#endif
}

static void *os_uefi_realloc(void *p, size_t size, size_t align) {
    if (!p) {
        return os_uefi_alloc(size, align, 0);
    }
    size_t old = ((os_uefi_block *)p - 1)->size;
    void  *q   = os_uefi_alloc(size, align, 0);
    if (q) {
        memcpy(q, p, old < size ? old : size);
        os_uefi_free(p);
    }
    return q;
}

void *malloc(size_t size) { return os_uefi_alloc(size, 0, 0); }
void *calloc(size_t count, size_t size) {
    if (size && count > (size_t)-1 / size) {
        return 0;
    }
    return os_uefi_alloc(count * size, 0, 1);
}
void *realloc(void *p, size_t size) { return os_uefi_realloc(p, size, 0); }
void  free(void *p) { os_uefi_free(p); }

/* The heap entry points rt/alloc.h and rt/heap.h declare. */
void *mi_malloc(size_t size) { return os_uefi_alloc(size, 0, 0); }
void *mi_malloc_small(size_t size) { return os_uefi_alloc(size, 0, 0); }
void *mi_zalloc(size_t size) { return os_uefi_alloc(size, 0, 1); }
void *mi_zalloc_small(size_t size) { return os_uefi_alloc(size, 0, 1); }
void *mi_malloc_aligned(size_t size, size_t align) { return os_uefi_alloc(size, align, 0); }
void *mi_zalloc_aligned(size_t size, size_t align) { return os_uefi_alloc(size, align, 1); }
void  mi_free(void *p) { os_uefi_free(p); }
void  mi_free_small_nonnull(void *p) { os_uefi_free(p); }

unsigned char *kairo_rt_heap_large_alloc(size_t size, size_t align, int zeroed) {
    return os_uefi_alloc(size, align, zeroed);
}
void kairo_rt_heap_large_free(unsigned char *p, size_t size) {
    (void)size;
    os_uefi_free(p);
}
/* A pool block cannot grow in place; shrinking keeps the block. */
_Bool kairo_rt_heap_resize(unsigned char *p, size_t old_size, size_t new_size, size_t align) {
    (void)p;
    (void)align;
    return new_size <= old_size;
}
unsigned char *kairo_rt_heap_realloc(unsigned char *p, size_t old_size, size_t new_size, size_t align) {
    (void)old_size;
    return os_uefi_realloc(p, new_size, align);
}

/* A static destructor's registration. Nothing runs at exit: firmware reclaims
 * the image's memory, and the image holds nothing else. */
int atexit(void (*fn)(void)) {
    (void)fn;
    return 0;
}

/* The Itanium ABI's form of the same registration, on the ELF arches. */
int __cxa_atexit(void (*fn)(void *), void *arg, void *dso) {
    (void)fn;
    (void)arg;
    (void)dso;
    return 0;
}
void *__dso_handle = &__dso_handle;

/* --- crash --------------------------------------------------------------- */

static void os_uefi_say(const unsigned char *msg, size_t len) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (!st || !st->ConOut) {
        return;
    }
    /* ConOut takes UCS-2 and wants CR before LF */
    CHAR16 buf[66];
    size_t n = 0;
    for (size_t i = 0; i <= len; ++i) {
        if (n >= 64 || i == len) {
            buf[n] = 0;
            st->ConOut->OutputString(st->ConOut, buf);
            n = 0;
            if (i == len) {
                break;
            }
        }
        if (msg[i] == '\n') {
            buf[n++] = '\r';
        }
        buf[n++] = msg[i];
    }
#else
    (void)msg;
    (void)len;
#endif
}

__attribute__((noreturn)) static void os_uefi_die(void) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (st && st->BootServices && os_uefi_image) {
        st->BootServices->Exit(os_uefi_image, EFI_ABORTED, 0, 0);
    }
#endif
    for (;;) {
        __builtin_trap();
    }
}

__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len) {
    os_uefi_say(msg, len);
    os_uefi_say((const unsigned char *)"\n", 1);
    os_uefi_die();
}

__attribute__((noreturn)) void kairo_rt_crash_exit(const unsigned char *msg, size_t len, int code) {
    (void)code;
    kairo_rt_crash(msg, len);
}

__attribute__((noreturn)) void kairo_rt_signal(const unsigned char *msg, size_t len, int sig) {
    (void)sig;
    kairo_rt_crash(msg, len);
}

__attribute__((noreturn, cold)) void kairo_rt_div_zero(void) {
    static const char msg[] = "kairo: division by zero";
    kairo_rt_crash((const unsigned char *)msg, sizeof msg - 1);
}

__attribute__((noreturn)) void abort(void) {
    static const char msg[] = "kairo: abort";
    kairo_rt_crash((const unsigned char *)msg, sizeof msg - 1);
}
