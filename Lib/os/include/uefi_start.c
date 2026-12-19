/* --- The Kairo Project ------------------- Lib/os/include/uefi_start.c --- *
 *
 *   The entry of a UEFI image. Firmware calls it with the image handle and
 *   the system table; it keeps both where the runtime (uefi_rt.c: the heap's
 *   pages, crash output on the console) and os::uefi find them, points the
 *   fault vectors at the runtime's handlers (os_uefi_vectors), gives the
 *   heap its grow hook, on riscv64 hands the scheduler and sys's clock the
 *   counter's rate from the firmware's device tree (fdt_hz.h), gives the
 *   main thread its thread-local storage (thread_rt.c), runs the image's
 *   static constructors, since no loader does, then runs the program's
 *   efi_main (uefi_main.c's, which calls main, when the program defines
 *   main instead) with the same arguments and returns its status to
 *   firmware, with the firmware's thread register and vectors put back.
 *   The float environment is set first (float_env.h), and the firmware's
 *   watchdog timer is off before any program code runs (uefi_rt.c).
 *   Static destructors do not run: firmware reclaims the image.
 *
 *   Linked when the entry is the default. Under --freestanding there is no
 *   heap and no scheduler: on aarch64, riscv64 and loongarch64 the entry is
 *   still this file's, and on x86 free_start.c's; both run uefi_rt.c's
 *   os_uefi_free_start, which does the same with the main thread's block in
 *   the entry's frame (COFF) or where the driver reserved it (ELF). The
 *   runtime is built against the firmware's headers there too, so a crash
 *   writes to ConOut and the image returns EFI_ABORTED. A program that names its own
 *   entry (--entry) gets no start code: the runtime has no system table,
 *   the heap is the static buffer alone, and a crash writes to the serial
 *   port on x86 and riscv64's SBI console and halts without a message
 *   elsewhere.
 *
 *   The target's default calling convention is UEFI's on every arch, so
 *   neither function carries an attribute.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>

size_t efi_main(void *image, void *system_table);
void   os_uefi_enter(void *image, void *system_table); /* uefi_rt.c */

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
#include "start_tls.h"
#include "float_env.h"
#include "vector_units.h"

void           os_uefi_vectors(int on);
unsigned char *os_uefi_more(size_t min_bytes, size_t *len);
void           kairo_static_heap_set_grow(unsigned char *(*hook)(size_t, size_t *));
void           os_thread_boot(void);
void           os_thread_boot_undo(void);
void           os_thread_shutdown(void);
#if defined(__riscv)
/* uefi_rt.c: the counter's rate from the firmware's device tree */
uint64_t os_uefi_fdt_hz(void);
void     os_thread_set_counter_hz(uint64_t hz);
#endif

size_t os_uefi_start(void *image, void *system_table) {
    os_vector_units_on();
    os_float_env_default();
    os_uefi_enter(image, system_table);
    kairo_static_heap_set_grow(os_uefi_more);
#if defined(__riscv)
    /* the time CSR has no register for its rate: the tree has it */
    uint64_t hz = os_uefi_fdt_hz();
    if (hz) {
        os_thread_set_counter_hz(hz);
    }
#endif
    /* before the constructors: any of them may touch a thread-local */
    os_thread_boot();
    os_run_ctors();
    size_t status = efi_main(image, system_table);
    os_thread_shutdown();
    os_thread_boot_undo();
    os_uefi_vectors(0);
    return status;
}
#else
/* --freestanding: one thread, no heap (uefi_rt.c) */
size_t os_uefi_free_start(void *image, void *system_table);

size_t os_uefi_start(void *image, void *system_table) { return os_uefi_free_start(image, system_table); }
#endif
