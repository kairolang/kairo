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
void os_x86_faults_uninstall(void);
#endif

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
_Bool kairo_static_heap_add_region(unsigned char *ptr, size_t len);
#endif

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
/* thread_rt.c: the firmware gate, and the counter's rate kept as boot
 * services end */
void os_uefi_gate(void (*fn)(void *), void *arg);
void os_thread_keep_hz(void);
void os_thread_boot_undo(void);
#else
/* A --freestanding build has no scheduler (thread_rt.c joins it only for a
 * symbol the program uses): one thread, firmware called in place. */
static void os_uefi_gate(void (*fn)(void *), void *arg) { fn(arg); }
static void os_thread_keep_hz(void) {}
static void os_thread_boot_undo(void) {}
#endif

void *os_uefi_image;
void *os_uefi_system_table;
/* set once ExitBootServices succeeded: no console, no boot services */
int os_uefi_exited;

/* --- heap ---------------------------------------------------------------- */

static unsigned char *os_uefi_more_fw(size_t min_bytes, size_t *len) {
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

static size_t os_uefi_exit_boot_services_fw(void) {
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
static size_t os_uefi_exit_boot_services_fw(void) { return (size_t)-1; }
#endif

/* --- delays ---------------------------------------------------------------- */

/* Waits at least `us` microseconds through the firmware (BootServices'
 * Stall). 0 when boot services are gone or absent. */
static int os_uefi_stall_fw(size_t us) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (!os_uefi_exited && st && st->BootServices) {
        return st->BootServices->Stall(us) == EFI_SUCCESS;
    }
#endif
    (void)us;
    return 0;
}

/* --- calls through the firmware gate -------------------------------------- */

static void os_rt_say_fw(const unsigned char *msg, size_t len);

/* Every firmware call of this file goes through os_uefi_gate (thread_rt.c):
 * from a thread other than main it runs on the gate's own stack, one call
 * at a time. A thread's stack may be 64 KiB; the firmware gets what UEFI
 * gives an application. */
struct os_uefi_more_args {
    size_t         min_bytes;
    size_t        *len;
    unsigned char *ret;
};
static void os_uefi_more_call(void *a) {
    struct os_uefi_more_args *m = a;
    m->ret                      = os_uefi_more_fw(m->min_bytes, m->len);
}
unsigned char *os_uefi_more(size_t min_bytes, size_t *len) {
    struct os_uefi_more_args a = {min_bytes, len, 0};
    os_uefi_gate(os_uefi_more_call, &a);
    return a.ret;
}

static void os_uefi_ebs_call(void *a) { *(size_t *)a = os_uefi_exit_boot_services_fw(); }
size_t os_uefi_exit_boot_services(void) {
    size_t r = 0;
    /* the counter's rate, while Stall can still time it */
    os_thread_keep_hz();
    os_uefi_gate(os_uefi_ebs_call, &r);
    return r;
}

struct os_uefi_stall_args {
    size_t us;
    int    ret;
};
static void os_uefi_stall_call(void *a) {
    struct os_uefi_stall_args *s = a;
    s->ret                       = os_uefi_stall_fw(s->us);
}
int os_uefi_stall(size_t us) {
    struct os_uefi_stall_args a = {us, 0};
    os_uefi_gate(os_uefi_stall_call, &a);
    return a.ret;
}

struct os_rt_say_args {
    const unsigned char *msg;
    size_t               len;
};
static void os_rt_say_call(void *a) {
    struct os_rt_say_args *m = a;
    os_rt_say_fw(m->msg, m->len);
}
void os_rt_say(const unsigned char *msg, size_t len) {
    struct os_rt_say_args a = {msg, len};
    os_uefi_gate(os_rt_say_call, &a);
}

/* --- crash --------------------------------------------------------------- */

/* The runtime's console: the firmware's ConOut while boot services are up,
 * else the serial port on x86. */
static void os_rt_say_fw(const unsigned char *msg, size_t len) {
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

static void os_uefi_exit_fw(void *unused) {
    (void)unused;
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (!os_uefi_exited && st && st->BootServices && os_uefi_image) {
        /* firmware runs on after Exit: its thread register and fault
         * vectors go back first, as when efi_main returns (uefi_start.c) */
        os_thread_boot_undo();
#if defined(__i386__) || defined(__x86_64__)
        os_x86_faults_uninstall();
#endif
        st->BootServices->Exit(os_uefi_image, EFI_ABORTED, 0, 0);
    }
#endif
}

__attribute__((noreturn)) static void os_uefi_die(void) {
    os_uefi_gate(os_uefi_exit_fw, 0);
    for (;;) {
#if defined(__i386__) || defined(__x86_64__)
        __asm__ volatile("cli; hlt");
#else
        __builtin_trap();
#endif
    }
}

void kairo_rt_crash_enter(void);

/* The report: the message and a newline, then the end. Entered only after
 * kairo_rt_crash_enter (nolibc_rt.c) gave this thread the crash. */
__attribute__((noreturn)) static void os_crash_report(const unsigned char *msg, size_t len) {
    if (!msg) {
        len = 0;
    }
    if (len > KAIRO_RT_CRASH_MAX) {
        len = KAIRO_RT_CRASH_MAX;
    }
    os_rt_say(msg, len);
    os_rt_say((const unsigned char *)"\n", 1);
    os_uefi_die();
}

__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len) {
    kairo_rt_crash_enter();
    os_crash_report(msg, len);
}

__attribute__((noreturn)) void kairo_rt_crash_exit(const unsigned char *msg, size_t len, int code) {
    kairo_rt_crash_enter();
    (void)code;
    os_crash_report(msg, len);
}

__attribute__((noreturn)) void kairo_rt_signal(const unsigned char *msg, size_t len, int sig) {
    kairo_rt_crash_enter();
    (void)sig;
    os_crash_report(msg, len);
}
