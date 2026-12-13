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
 *   efi_main with the same arguments and returns its status to firmware,
 *   with the firmware's thread register and vectors put back. Static
 *   destructors do not run: firmware reclaims the image.
 *
 *   Linked when the entry is the default. Under --freestanding there is no
 *   heap and no scheduler: on aarch64, riscv64 and loongarch64 the entry is
 *   still this file's, which keeps the image handle and system table and
 *   installs the vectors, then runs efi_main: the runtime is built against
 *   the firmware's headers here too, so a crash writes to ConOut and the
 *   image returns EFI_ABORTED; on x86 the entry is efi_main itself, and a
 *   crash there writes to the serial port. A program that names its own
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

extern void *os_uefi_image;
extern void *os_uefi_system_table;

size_t efi_main(void *image, void *system_table);

void os_uefi_vectors(int on);

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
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

#endif /* __KAIRO_SYSTEM_STATIC_HEAP__ */

#include "vector_units.h"

/* What every entry does next, either build. */
static void os_uefi_enter(void *image, void *system_table) {
    os_uefi_image        = image;
    os_uefi_system_table = system_table;
    os_uefi_vectors(1);
}

#ifdef __KAIRO_SYSTEM_STATIC_HEAP__
size_t os_uefi_start(void *image, void *system_table) {
    os_vector_units_on();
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
    os_uefi_ctors();
    size_t status = efi_main(image, system_table);
    os_thread_shutdown();
    os_thread_boot_undo();
    os_uefi_vectors(0);
    return status;
}
#else
/* --freestanding: one thread, no heap */
size_t os_uefi_start(void *image, void *system_table) {
    os_vector_units_on();
    os_uefi_enter(image, system_table);
    size_t status = efi_main(image, system_table);
    os_uefi_vectors(0);
    return status;
}
#endif
