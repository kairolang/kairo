/* --- The Kairo Project ------------------- Lib/os/include/uefi_start.c --- *
 *
 *   The entry of a UEFI image. Firmware calls it with the image handle and
 *   the system table; it keeps both where the runtime (uefi_rt.c: the heap's
 *   pages, crash output on the console) and os::uefi find them, gives the
 *   heap its grow hook, points the x86 fault vectors at the runtime's
 *   handlers, on riscv64 hands the scheduler and sys's clock the counter's
 *   rate from the firmware's device tree (fdt_hz.h), gives the main thread
 *   its thread-local storage (thread_rt.c), runs the image's static
 *   constructors, since no loader does, then runs the program's efi_main
 *   with the same arguments and returns its status to firmware, with the
 *   firmware's thread register put back. Static destructors do not run:
 *   firmware reclaims the image.
 *
 *   Linked when the entry is the default. A program that names its own entry
 *   (--entry), or a --freestanding one (entry efi_main), gets no start code,
 *   and the runtime then has no system table: the heap is the static buffer
 *   alone, and a crash writes to the serial port on x86 and traps without a
 *   message elsewhere.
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

extern void *os_uefi_image;
extern void *os_uefi_system_table;

size_t efi_main(void *image, void *system_table);

unsigned char *os_uefi_more(size_t min_bytes, size_t *len);
void           kairo_static_heap_set_grow(unsigned char *(*hook)(size_t, size_t *));
#if defined(__i386__) || defined(__x86_64__)
void os_x86_faults_install(void);
void os_x86_faults_uninstall(void);
#endif
void os_thread_boot(void);
void os_thread_boot_undo(void);
void os_thread_shutdown(void);
#if defined(__riscv)
/* uefi_rt.c: the counter's rate from the firmware's device tree */
uint64_t os_uefi_fdt_hz(void);
void     os_thread_set_counter_hz(uint64_t hz);
#endif

typedef void (*os_uefi_ctor)(void);

#ifdef __ELF__
/* .init_array, bounded by the linker */
extern os_uefi_ctor __init_array_start[];
extern os_uefi_ctor __init_array_end[];

static void os_uefi_ctors(void) {
    for (os_uefi_ctor *f = __init_array_start; f != __init_array_end; ++f) {
        (*f)();
    }
}
#else
/* .ctors as the linker lays it out for a GNU-environment PE image: a -1
 * word, the constructors in reverse order of priority, a null word */
extern os_uefi_ctor __CTOR_LIST__[];

static void os_uefi_ctors(void) {
    size_t n = 0;
    while (__CTOR_LIST__[n + 1]) {
        ++n;
    }
    for (; n >= 1; --n) {
        __CTOR_LIST__[n]();
    }
}
#endif

size_t os_uefi_start(void *image, void *system_table) {
    os_uefi_image        = image;
    os_uefi_system_table = system_table;
    kairo_static_heap_set_grow(os_uefi_more);
#if defined(__i386__) || defined(__x86_64__)
    os_x86_faults_install();
#endif
#if defined(__riscv)
    /* the time CSR has no register for its rate: the tree has it */
    uint64_t hz = os_uefi_fdt_hz();
    if (hz) {
        os_thread_set_counter_hz(hz);
    }
#endif
    /* before the constructors: any of them may touch a thread-local */
    os_thread_boot();
    os_uefi_ctors();
    size_t status = efi_main(image, system_table);
    os_thread_shutdown();
    os_thread_boot_undo();
#if defined(__i386__) || defined(__x86_64__)
    os_x86_faults_uninstall();
#endif
    return status;
}
