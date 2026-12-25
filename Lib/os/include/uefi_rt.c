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
 *               console, it goes to the serial port on x86 (x86_rt.c),
 *               the SBI firmware's console on riscv64, elsewhere the UART
 *               ACPI's SPCR table or the device tree names (board_uart.h;
 *               with neither, none), and the machine halts. A
 *               --freestanding image is built against the same firmware
 *               headers, so it has all of this but the heap.
 *     traps     os_uefi_vectors, from the start code: x86's fault gates
 *               (x86_rt.c), on aarch64 and riscv64 armrv_trap.h's vectors
 *               that take the image's faults and pass the firmware's own
 *               faults and every interrupt on to the firmware's;
 *               put back before the image returns to the firmware. Once
 *               boot services are gone the runtime's own vectors take
 *               every trap there.
 *     args      the arguments (args.h), read at the entry: the UEFI
 *               Shell's, else the image's path and LoadOptions.
 *     tables    os_uefi_acpi_rsdp (acpi.h reads the tables from it) and
 *               os_uefi_fdt find the firmware's ACPI tables and device
 *               tree (the scheduler's cores, the UART).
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
#include <string.h>

#include "args.h"
#include "fdt_hz.h"
#include "rt/crash.h"

#if __has_include(<Uefi.h>)
#include <Uefi.h>
#include <Protocol/LoadedImage.h>
#include <Protocol/ShellParameters.h>
#define OS_UEFI_FIRMWARE 1
#endif

#if defined(__i386__) || defined(__x86_64__)
void os_x86_say(const unsigned char *msg, size_t len);
void os_x86_faults_install(void);
void os_x86_faults_uninstall(void);
#endif

#if defined(__aarch64__) || defined(__riscv)
#define OS_TRAP_FW 1
#include "armrv.h"
#include "armrv_trap.h"
#endif
#include "acpi.h"
#include "board_uart.h"
#include "fdt.h"

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
_Bool kairo_static_heap_add_region(unsigned char *ptr, size_t len);
#endif

/* thread_rt.c's, or under --freestanding this file's: the firmware's
 * thread register back */
void os_thread_boot_undo(void);

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
/* thread_rt.c: the firmware gate, and the counter's rate kept as boot
 * services end */
void os_uefi_gate(void (*fn)(void *), void *arg);
void os_thread_keep_hz(void);
void os_thread_ebs_before(void);
void os_thread_ebs_after(int ok);
void os_thread_release_cores(void);
#if defined(__loongarch__)
void os_la_vectors(int on); /* thread_rt.c */
#endif
#else
/* A --freestanding build has no scheduler (thread_rt.c joins it only for a
 * symbol the program uses): one thread, firmware called in place. */
static void os_uefi_gate(void (*fn)(void *), void *arg) { fn(arg); }
static void os_thread_keep_hz(void) {}
static void os_thread_ebs_before(void) {}
static void os_thread_ebs_after(int ok) { (void)ok; }
static void os_thread_release_cores(void) {}
#if defined(__loongarch__)
static void os_la_vectors(int on) { (void)on; }
#endif
#endif
__attribute__((noreturn)) void os_halt(void); /* nolibc_rt.c */

#ifdef OS_UEFI_FIRMWARE
int os_uefi_image_range(uintptr_t *base, uintptr_t *size);
#endif

void *os_uefi_image;
void *os_uefi_system_table;
/* set once ExitBootServices succeeded: no console, no boot services */
int os_uefi_exited;

/* --- traps --------------------------------------------------------------- */

/* The image's fault vectors while boot services are up (on), the
 * firmware's back before the image returns to it (off). */
void os_uefi_vectors(int on) {
#if defined(__i386__) || defined(__x86_64__)
    if (on) {
        os_x86_faults_install();
    } else {
        os_x86_faults_uninstall();
    }
#elif defined(__aarch64__) || defined(__riscv)
    /* the runtime's own since ExitBootServices */
    if (os_uefi_exited) {
        return;
    }
    if (on) {
#ifdef OS_UEFI_FIRMWARE
        uintptr_t b = 0, s = 0;
        if (os_uefi_image_range(&b, &s)) {
            os_trap_img_lo   = b;
            os_trap_img_size = s;
        }
#endif
        os_trap_install_fw();
    } else {
        os_trap_restore_fw();
    }
#elif defined(__loongarch__)
    os_la_vectors(on);
#else
    (void)on;
#endif
}

#ifdef OS_UEFI_FIRMWARE
/* The image's arguments (args.h): the UEFI Shell's, already split, else the
 * image's path and then LoadOptions. Out of line, so os_uefi_enter stays the
 * few instructions every entry runs before anything else. */
__attribute__((noinline)) static void os_uefi_args(void) {
    EFI_BOOT_SERVICES             *bs     = ((EFI_SYSTEM_TABLE *)os_uefi_system_table)->BootServices;
    EFI_GUID                       shell  = EFI_SHELL_PARAMETERS_PROTOCOL_GUID;
    EFI_GUID                       loaded = EFI_LOADED_IMAGE_PROTOCOL_GUID;
    EFI_SHELL_PARAMETERS_PROTOCOL *sp     = 0;
    EFI_LOADED_IMAGE_PROTOCOL     *li     = 0;
    if (bs->HandleProtocol(os_uefi_image, &shell, (void **)&sp) == EFI_SUCCESS && sp && sp->Argc && sp->Argv) {
        for (UINTN i = 0; i < sp->Argc; ++i) {
            os_args_split(&os_args_table, sp->Argv[i], sp->Argv[i] ? (size_t)-1 : 0, 1, OS_ARGS_WHOLE);
        }
        return;
    }
    if (bs->HandleProtocol(os_uefi_image, &loaded, (void **)&li) != EFI_SUCCESS || !li) {
        return;
    }
    os_args_path(&os_args_table, (const unsigned char *)li->FilePath);
    os_args_split(&os_args_table, li->LoadOptions, os_args_text(li->LoadOptions, li->LoadOptionsSize), 1, OS_ARGS_SHELL);
}
#endif

/* What every entry does first, after the vector units: keeps the image
 * handle and the system table where the runtime and os::uefi find them,
 * turns the firmware's watchdog off, reads the arguments, and points the
 * fault vectors at the runtime's. */
void os_uefi_enter(void *image, void *system_table) {
    os_uefi_image        = image;
    os_uefi_system_table = system_table;
#ifdef OS_UEFI_FIRMWARE
    /* firmware arms a 5 minute reset for every image it starts; a program
     * that wants one calls SetWatchdogTimer itself. The status is ignored:
     * firmware without a watchdog returns EFI_UNSUPPORTED. */
    EFI_SYSTEM_TABLE *st = system_table;
    if (st && st->BootServices) {
        st->BootServices->SetWatchdogTimer(0, 0, 0, NULL);
        os_uefi_args();
    }
#endif
    os_uefi_vectors(1);
}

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
#if defined(__aarch64__) || defined(__riscv)
    /* the firmware's vectors go with it; interrupts stay off until the
     * scheduler owns the timer */
    os_trap_install();
#endif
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
#if defined(OS_UEFI_FIRMWARE)
static EFI_BOOT_SERVICES *os_uefi_bs(void) {
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    return !os_uefi_exited && st ? st->BootServices : 0;
}

/* Where the firmware loaded this image (LoadedImage's ImageBase and
 * ImageSize): the scheduler switches, and the fault vectors report, only
 * in the image's own code. 0 without the protocol. */
int os_uefi_image_range(uintptr_t *base, uintptr_t *size) {
    EFI_BOOT_SERVICES         *bs = os_uefi_bs();
    EFI_GUID                   g  = EFI_LOADED_IMAGE_PROTOCOL_GUID;
    EFI_LOADED_IMAGE_PROTOCOL *li = 0;
    if (!bs || !os_uefi_image || bs->HandleProtocol(os_uefi_image, &g, (void **)&li) != EFI_SUCCESS || !li) {
        return 0;
    }
    *base = (uintptr_t)li->ImageBase;
    *size = (uintptr_t)li->ImageSize;
    return 1;
}
#endif

#if defined(OS_UEFI_FIRMWARE) && defined(__KAIRO_SYSTEM_STATIC_HEAP__)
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

#include <Pi/PiMultiPhase.h>
#include <Protocol/MpService.h>

static EFI_MP_SERVICES_PROTOCOL *os_uefi_mp;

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

/* One page no one reuses, before or after the image (EfiReservedMemoryType):
 * where a core the scheduler took from the firmware's start code waits once
 * the image is gone. 0 when there is none. */
uintptr_t os_uefi_reserved_page(void) {
    EFI_BOOT_SERVICES   *bs = os_uefi_bs();
    EFI_PHYSICAL_ADDRESS a  = 0;
    if (!bs || bs->AllocatePages(AllocateAnyPages, EfiReservedMemoryType, 1, &a) != EFI_SUCCESS) {
        return 0;
    }
    return (uintptr_t)a;
}

#if defined(__i386__) || defined(__x86_64__)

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
#endif
#endif

/* --- the firmware's tables ---------------------------------------------- */

/* The configuration table entry with `guid` (16 bytes), or 0. Its memory is
 * the firmware's reserved or ACPI memory, which the heap never takes, so it
 * stays readable after ExitBootServices. */
static const void *os_uefi_config(const unsigned char *guid) {
#ifdef OS_UEFI_FIRMWARE
    EFI_SYSTEM_TABLE *st = os_uefi_system_table;
    for (UINTN i = 0; st && i < st->NumberOfTableEntries; ++i) {
        const unsigned char *g = (const unsigned char *)&st->ConfigurationTable[i].VendorGuid;
        int                  n = 0;
        while (n < 16 && g[n] == guid[n]) {
            ++n;
        }
        if (n == 16) {
            return st->ConfigurationTable[i].VendorTable;
        }
    }
#else
    (void)guid;
#endif
    return 0;
}

/* ACPI 2.0's root pointer (acpi.h reads the tables from it), or 0. */
const void *os_uefi_acpi_rsdp(void) {
    static const unsigned char acpi20[16] = {0x71, 0xe8, 0x68, 0x88, 0xf1, 0xe4, 0xd3, 0x11,
                                             0xbc, 0x22, 0x00, 0x80, 0xc7, 0x3c, 0x88, 0x81};
    return os_uefi_config(acpi20);
}

/* The firmware's device tree (EFI_DTB_TABLE_GUID), or 0. */
const void *os_uefi_fdt(void) {
    static const unsigned char dtb[16] = {0xd5, 0x21, 0xb6, 0xb1, 0x9c, 0xf1, 0xa5, 0x41,
                                          0x83, 0x0b, 0xd9, 0x15, 0x2c, 0x69, 0xaa, 0xe0};
    return os_uefi_config(dtb);
}

/* --- the console without the firmware's ------------------------------------ */

#if defined(__aarch64__) || defined(__loongarch__)
/* The UART SPCR names, else the device tree's; none without either: no
 * board address is guessed on firmware, where it may be anything. Found
 * once. */
static void os_uefi_uart_say(const unsigned char *msg, size_t len) {
    static int            found;
    static struct os_uart u;
    if (!found) {
        found = 1;
        if (!os_uart_spcr(os_acpi_find((const unsigned char *)os_uefi_acpi_rsdp(), "SPCR"), &u)) {
            os_uart_fdt(os_uefi_fdt(), &u);
        }
    }
    os_uart_write(&u, msg, len);
}
#elif defined(__riscv)
/* The SBI firmware's console: the debug console extension, else the legacy
 * console_putchar (extension 0x01), which every SBI firmware that lacks
 * the former has. Needs no table, so a --freestanding image has it too. */
static void os_sbi_say(const unsigned char *msg, size_t len) {
    static int dbcn = -1;
    if (dbcn < 0) {
        dbcn = os_sbi_has(OS_SBI_DBCN);
    }
    for (size_t i = 0; i < len; ++i) {
        if (msg[i] == '\n') {
            if (dbcn) {
                os_sbi(OS_SBI_DBCN, 2, '\r', 0, 0);
            } else {
                os_sbi(1, 0, '\r', 0, 0);
            }
        }
        if (dbcn) {
            os_sbi(OS_SBI_DBCN, 2, msg[i], 0, 0);
        } else {
            os_sbi(1, 0, msg[i], 0, 0);
        }
    }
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
/* The counter's rate from the device tree the firmware lists in the
 * configuration tables (the time CSR has no register for it). 0 when there
 * is no tree, or it is not sound or has no rate. */
uint64_t os_uefi_fdt_hz(void) { return os_fdt_timebase_hz(os_uefi_fdt()); }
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
 * else the serial port on x86, SBI's console on riscv64, the tables' UART
 * elsewhere. */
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
#elif defined(__riscv)
    os_sbi_say(msg, len);
#elif defined(__aarch64__) || defined(__loongarch__)
    os_uefi_uart_say(msg, len);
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
        os_uefi_vectors(0);
        st->BootServices->Exit(os_uefi_image, EFI_ABORTED, 0, 0);
    }
#endif
}

__attribute__((noreturn)) static void os_uefi_die(void) {
    os_uefi_gate(os_uefi_exit_fw, 0);
    /* no firmware left to return to (or none known): halt, not a trap, which
     * would go to whatever vectors are installed */
    os_halt();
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

/* x86's COFF code generation calls __main at the top of main, MinGW's hook
 * for the static constructors: the start code has run them already. */
void __main(void) {}

/* --- --freestanding ------------------------------------------------------ */

#ifndef __KAIRO_SYSTEM_STATIC_HEAP__

/* The entry's work with no heap and no scheduler (uefi_start.c on aarch64,
 * riscv64 and loongarch64, free_start.c on x86): this file has the TLS
 * template, since thread_rt.c is not linked. */
#define OS_TLS_TEMPLATE
#define OS_TLS_WEAK_BOUNDS
#include "start_tls.h"
#include "float_env.h"
#include "vector_units.h"

size_t efi_main(void *image, void *system_table);

#if defined(__ELF__)
/* The main thread's block, which the driver reserves in .bss. Weak: a link
 * without it reads null here and the image runs with no thread register. */
extern unsigned char __kairo_tls_block[] __attribute__((weak));
extern unsigned char __kairo_tls_block_end[] __attribute__((weak));
#endif

void os_thread_boot_undo(void) { os_tls_main_undo(); }

/* Firmware's arguments in, efi_main's status out: the vector units, the
 * float environment, the table and the vectors, the main thread's thread-local storage (on COFF in
 * this frame, which outlives efi_main), the static constructors, efi_main,
 * then the firmware's register and vectors back. */
size_t os_uefi_free_start(void *image, void *system_table) {
    os_vector_units_on();
    os_float_env_default();
    os_uefi_enter(image, system_table);
    os_tls_image(&os_tls);
    const char *why = 0;
#if defined(__ELF__)
    if (__kairo_tls_block) {
        why = os_tls_main_boot(__kairo_tls_block, (size_t)(__kairo_tls_block_end - __kairo_tls_block));
    }
#else
    size_t         n   = os_tls_block_size();
    unsigned char *mem = (unsigned char *)os_round((uintptr_t)__builtin_alloca(n + os_tls.align), os_tls.align);
    why                = os_tls_main_boot(mem, n);
#endif
    if (why) {
        kairo_rt_crash((const unsigned char *)why, strlen(why));
    }
    os_run_ctors();
    size_t status = efi_main(image, system_table);
    os_tls_main_undo();
    os_uefi_vectors(0);
    return status;
}

#endif
