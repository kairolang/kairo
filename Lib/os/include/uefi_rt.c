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
#include <stdint.h>

#include "fdt_hz.h"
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
void os_thread_ebs_before(void);
void os_thread_ebs_after(int ok);
void os_thread_release_cores(void);
#else
/* A --freestanding build has no scheduler (thread_rt.c joins it only for a
 * symbol the program uses): one thread, firmware called in place. */
static void os_uefi_gate(void (*fn)(void *), void *arg) { fn(arg); }
static void os_thread_keep_hz(void) {}
static void os_thread_boot_undo(void) {}
static void os_thread_ebs_before(void) {}
static void os_thread_ebs_after(int ok) { (void)ok; }
static void os_thread_release_cores(void) {}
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

static size_t os_uefi_ebs_body(void);

/* The scheduler (thread_rt.c) gets its cores back from MP Services before
 * the firmware goes, and starts them itself after; a failed exit lends them
 * again. Its "after" runs once the heap has the exited firmware's memory. */
static size_t os_uefi_exit_boot_services_fw(void) {
    if (os_uefi_exited) {
        return EFI_SUCCESS;
    }
    os_thread_ebs_before();
    size_t r = os_uefi_ebs_body();
    os_thread_ebs_after(r == EFI_SUCCESS);
    return r;
}

static size_t os_uefi_ebs_body(void) {
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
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

/* --- the scheduler's firmware calls (thread_rt.c) --------------------------- */

/* Made on the boot core with boot services up, directly: the scheduler
 * calls them from its own start and from inside the firmware gate. */
#if defined(OS_UEFI_FIRMWARE) && defined(__KAIRO_SYSTEM_STATIC_HEAP__) && (defined(__i386__) || defined(__x86_64__))
#include <Pi/PiMultiPhase.h>
#include <Protocol/MpService.h>

static EFI_MP_SERVICES_PROTOCOL *os_uefi_mp;

static EFI_BOOT_SERVICES *os_uefi_bs(void) {
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    return !os_uefi_exited && st ? st->BootServices : 0;
}

/* The cores MP Services can lend: enabled and healthy, not the boot core
 * (StatusFlag bits 1 and 2, not 0); their APIC ids and processor numbers.
 * 0 without the protocol. */
int os_uefi_mp_list(uint32_t *apic_ids, uintptr_t *numbers, int max) {
    EFI_BOOT_SERVICES *bs = os_uefi_bs();
    EFI_GUID           g  = EFI_MP_SERVICES_PROTOCOL_GUID;
    if (!bs || bs->LocateProtocol(&g, NULL, (void **)&os_uefi_mp) != EFI_SUCCESS || !os_uefi_mp) {
        os_uefi_mp = 0;
        return 0;
    }
    UINTN total = 0, enabled = 0;
    if (os_uefi_mp->GetNumberOfProcessors(os_uefi_mp, &total, &enabled) != EFI_SUCCESS) {
        return 0;
    }
    int n = 0;
    for (UINTN i = 0; i < total && n < max; ++i) {
        EFI_PROCESSOR_INFORMATION info;
        if (os_uefi_mp->GetProcessorInfo(os_uefi_mp, i, &info) != EFI_SUCCESS || (info.StatusFlag & 7) != 6) {
            continue;
        }
        apic_ids[n] = (uint32_t)info.ProcessorId;
        numbers[n]  = i;
        ++n;
    }
    return n;
}

/* StartupThisAP in event mode with no timeout: returns at once, the
 * procedure runs until it returns. 0 when the firmware refuses (a firmware
 * past ReadyToBoot may, EFI_UNSUPPORTED), and the core stays its own. */
int os_uefi_mp_start(uintptr_t number, void (*fn)(void *), void *arg, void **event) {
    EFI_BOOT_SERVICES *bs = os_uefi_bs();
    EFI_EVENT          ev = 0;
    if (!bs || !os_uefi_mp || bs->CreateEvent(0, 0, NULL, NULL, &ev) != EFI_SUCCESS) {
        return 0;
    }
    if (os_uefi_mp->StartupThisAP(os_uefi_mp, (EFI_AP_PROCEDURE)fn, number, ev, 0, arg, NULL) != EFI_SUCCESS) {
        bs->CloseEvent(ev);
        return 0;
    }
    *event = ev;
    return 1;
}

/* Whether the firmware has seen the procedure end; else a 1 ms Stall. */
int os_uefi_event_done(void *event) {
    EFI_BOOT_SERVICES *bs = os_uefi_bs();
    if (!bs || bs->CheckEvent(event) == EFI_SUCCESS) {
        return 1;
    }
    bs->Stall(1000);
    return 0;
}

void os_uefi_event_close(void *event) {
    EFI_BOOT_SERVICES *bs = os_uefi_bs();
    if (bs) {
        bs->CloseEvent(event);
    }
}

/* A page below 0x9F000 for the trampoline that starts the cores after
 * ExitBootServices (a SIPI vector names pages 0x01 to 0x9E); EfiLoaderData,
 * so the heap never gets it. 0 when there is none. */
uintptr_t os_uefi_low_page(void) {
    EFI_BOOT_SERVICES   *bs = os_uefi_bs();
    EFI_PHYSICAL_ADDRESS a  = 0x9EFFF;
    if (!bs || bs->AllocatePages(AllocateMaxAddress, EfiLoaderData, 1, &a) != EFI_SUCCESS) {
        return 0;
    }
    return a >= 0x1000 ? (uintptr_t)a : 0;
}

/* Whether the firmware runs at TPL_APPLICATION, as its own timer handler
 * reads it. RestoreTPL may turn interrupts on. */
int os_uefi_tpl_low(void) {
    EFI_BOOT_SERVICES *bs = os_uefi_bs();
    if (!bs) {
        return 0;
    }
    EFI_TPL old = bs->RaiseTPL(TPL_HIGH_LEVEL);
    bs->RestoreTPL(old);
    return old <= TPL_APPLICATION;
}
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

#if defined(__KAIRO_SYSTEM_STATIC_HEAP__) && defined(__riscv)
#ifdef OS_UEFI_FIRMWARE
#include <Guid/Fdt.h>
#endif

/* The counter's rate from the device tree the firmware lists in the
 * configuration tables (the time CSR has no register for it). 0 when there
 * is no tree, or it is not sound or has no rate. */
uint64_t os_uefi_fdt_hz(void) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    if (!st || !st->ConfigurationTable) {
        return 0;
    }
    EFI_GUID g = FDT_TABLE_GUID;
    for (UINTN i = 0; i < st->NumberOfTableEntries; ++i) {
        const unsigned char *a = (const unsigned char *)&g, *b = (const unsigned char *)&st->ConfigurationTable[i].VendorGuid;
        size_t               n = 0;
        while (n < sizeof g && a[n] == b[n]) {
            ++n;
        }
        if (n == sizeof g) {
            return os_fdt_timebase_hz(st->ConfigurationTable[i].VendorTable);
        }
    }
#endif
    return 0;
}
#endif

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
        /* firmware runs on after Exit: its cores, interrupt gates, thread
         * register and fault vectors go back first, as when efi_main
         * returns (uefi_start.c) */
        os_thread_release_cores();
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
