/* --- The Kairo Project ---------------------- Lib/os/include/uefi_rt.c --- *
 *
 *   The firmware half of a UEFI image's runtime (nolibc_rt.c has the rest).
 *
 *     heap      the grow hook StaticHeap calls when a request fits nowhere:
 *               AllocatePages (EfiLoaderData), so memory the heap holds is
 *               never boot-services memory and stays the program's after
 *               ExitBootServices. uefi_start.c installs it.
 *     exit      os_uefi_exit_boot_services: ExitBootServices with a fresh
 *               memory map, then every EfiConventionalMemory range of that
 *               map is added to the heap and the grow hook gives no more.
 *               A --freestanding program has no StaticHeap (no
 *               __KAIRO_SYSTEM_STATIC_HEAP__) and gets only the exit.
 *     crash     the message goes to the console (ConOut), then the image
 *               exits with EFI_ABORTED. After ExitBootServices, or with no
 *               console, it goes to the serial port on x86 (x86_rt.c), and
 *               the machine halts.
 *
 *   The system table comes from uefi_start.c. The firmware interface types
 *   come from the sysroot's <Uefi.h>; built without it, the heap is the
 *   static buffer alone and a crash traps.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>

#include "rt/crash.h"

#if __has_include(<Uefi.h>)
#include <Uefi.h>
#define OS_UEFI_FIRMWARE 1
#endif

#if defined(__i386__) || defined(__x86_64__)
void os_x86_say(const unsigned char *msg, size_t len);
#endif

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
_Bool kairo_static_heap_add_region(unsigned char *ptr, size_t len);
#endif

void *os_uefi_image;
void *os_uefi_system_table;
/* set once ExitBootServices succeeded: no console, no boot services */
int os_uefi_exited;

/* --- heap ---------------------------------------------------------------- */

unsigned char *os_uefi_more(size_t min_bytes, size_t *len) {
    *len = 0;
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (os_uefi_exited || !st || !st->BootServices || min_bytes > (size_t)-1 - EFI_PAGE_MASK) {
        return 0;
    }
    UINTN                pages = EFI_SIZE_TO_PAGES(min_bytes);
    EFI_PHYSICAL_ADDRESS at    = 0;
    if (st->BootServices->AllocatePages(AllocateAnyPages, EfiLoaderData, pages, &at) != EFI_SUCCESS) {
        return 0;
    }
    /* a page above what a pointer reaches (ia32) is no use */
    if (at > (EFI_PHYSICAL_ADDRESS)(size_t)-1 - EFI_PAGES_TO_SIZE(pages) + 1) {
        st->BootServices->FreePages(at, pages);
        return 0;
    }
    *len = EFI_PAGES_TO_SIZE(pages);
    return (unsigned char *)(size_t)at;
#else
    (void)min_bytes;
    return 0;
#endif
}

/* --- exit ---------------------------------------------------------------- */

#ifdef OS_UEFI_FIRMWARE
/* Room for the map. GetMemoryMap says how much it needs, and allocating
 * this buffer adds a descriptor or two, hence the slack. */
static void  *os_uefi_map;
static UINTN  os_uefi_map_size;

size_t os_uefi_exit_boot_services(void) {
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (os_uefi_exited) {
        return EFI_SUCCESS;
    }
    if (!st || !st->BootServices || !os_uefi_image) {
        return EFI_NOT_READY;
    }
    EFI_BOOT_SERVICES *bs = st->BootServices;
    UINTN              key = 0, dsize = 0;
    UINT32             dver   = 0;
    EFI_STATUS         status = EFI_BUFFER_TOO_SMALL;
    /* ExitBootServices fails with EFI_INVALID_PARAMETER when the map
     * changed after it was read: read it again and retry */
    for (int tries = 0; tries < 8; ++tries) {
        UINTN size = os_uefi_map_size;
        status     = bs->GetMemoryMap(&size, os_uefi_map, &key, &dsize, &dver);
        if (status == EFI_BUFFER_TOO_SMALL) {
            if (os_uefi_map) {
                bs->FreePool(os_uefi_map);
            }
            os_uefi_map_size = size + 8 * (dsize ? dsize : sizeof(EFI_MEMORY_DESCRIPTOR));
            if (bs->AllocatePool(EfiLoaderData, os_uefi_map_size, &os_uefi_map) != EFI_SUCCESS) {
                os_uefi_map      = 0;
                os_uefi_map_size = 0;
                return EFI_OUT_OF_RESOURCES;
            }
            continue;
        }
        if (status != EFI_SUCCESS) {
            return status;
        }
        status = bs->ExitBootServices(os_uefi_image, key);
        if (status == EFI_SUCCESS) {
            os_uefi_map_size = size;
            break;
        }
    }
    if (status != EFI_SUCCESS) {
        return status;
    }
    os_uefi_exited = 1;
#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
    for (UINTN at = 0; at + dsize <= os_uefi_map_size; at += dsize) {
        EFI_MEMORY_DESCRIPTOR *d = (EFI_MEMORY_DESCRIPTOR *)((unsigned char *)os_uefi_map + at);
        if (d->Type != EfiConventionalMemory || d->NumberOfPages == 0) {
            continue;
        }
        EFI_PHYSICAL_ADDRESS lo = d->PhysicalStart;
        EFI_PHYSICAL_ADDRESS n  = EFI_PAGES_TO_SIZE(d->NumberOfPages);
        /* page 0 stays unused: null must not be a block */
        if (lo == 0) {
            lo += EFI_PAGE_SIZE;
            n -= EFI_PAGE_SIZE;
        }
        if (n == 0 || lo > (EFI_PHYSICAL_ADDRESS)(size_t)-1) {
            continue;
        }
        if (n - 1 > (EFI_PHYSICAL_ADDRESS)(size_t)-1 - lo) {
            n = (EFI_PHYSICAL_ADDRESS)(size_t)-1 - lo + 1;
        }
        kairo_static_heap_add_region((unsigned char *)(size_t)lo, (size_t)n);
    }
#endif
    return EFI_SUCCESS;
}
#else
size_t os_uefi_exit_boot_services(void) { return (size_t)-1; }
#endif

/* --- crash --------------------------------------------------------------- */

static void os_uefi_say(const unsigned char *msg, size_t len) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (!os_uefi_exited && st && st->ConOut) {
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
        return;
    }
#endif
#if defined(__i386__) || defined(__x86_64__)
    os_x86_say(msg, len);
#else
    (void)msg;
    (void)len;
#endif
}

__attribute__((noreturn)) static void os_uefi_die(void) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (!os_uefi_exited && st && st->BootServices && os_uefi_image) {
        st->BootServices->Exit(os_uefi_image, EFI_ABORTED, 0, 0);
    }
#endif
    for (;;) {
#if defined(__i386__) || defined(__x86_64__)
        __asm__ volatile("cli; hlt");
#else
        __builtin_trap();
#endif
    }
}

__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len) {
    if (!msg) {
        len = 0;
    }
    if (len > KAIRO_RT_CRASH_MAX) {
        len = KAIRO_RT_CRASH_MAX;
    }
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
