/* --- The Kairo Project ------------------- Lib/os/include/free_start.c --- *
 *
 *   The entry of a program built --freestanding: what an OS's loader and C
 *   runtime would do before main, on a target where neither runs.
 *
 *     1. the vector units (vector_units.h), on 32-bit x86 before any
 *        compiled code, then with no OS the float environment
 *        (float_env.h: what an OS gives a process);
 *     2. with no OS, the fault vectors, so a fault reaches the crash
 *        handler or a @handler(signal) (x86_rt.c, armrv_trap.h), and the
 *        crash's default output: the serial port with no OS on x86, the
 *        board's UART on the virt board, the firmware's console on UEFI;
 *     3. the main thread's thread-local storage, where the target can set
 *        the thread register (start_tls.h): in the block the driver
 *        reserves on ELF (__kairo_tls_block to __kairo_tls_block_end), in
 *        this entry's frame on COFF. Where the runtime has the scheduler
 *        (__KAIRO_SYSTEM_STATIC_HEAP__), thread_rt.c takes the block. On an
 *        x86 OS (__kairo_no_thread_register__) this entry sets no register,
 *        and a thread global faults on its first access;
 *     4. the static constructors (.init_array, .ctors on PE);
 *     5. main (efi_main on UEFI: the program's, or uefi_main.c's, which
 *        calls main), whose status goes out the way the target
 *        has: returned to the image's start code with no OS on x86 (which
 *        halts), the power off on the virt board, returned to firmware on
 *        UEFI, exit_group on Linux.
 *
 *   The entry is os_free_start, called as each target calls an entry:
 *
 *     x86, no OS          (magic, info) from the image's start code, as
 *                         legacy_start.cc
 *     aarch64, riscv64    (a0, a1) from the image's start code, as
 *       no OS             virt_start.cc
 *     UEFI                (image, system table) from firmware; aarch64,
 *                         riscv64 and loongarch64 enter at uefi_start.c's
 *                         os_uefi_start, which does the same
 *     Linux               the kernel's initial stack (start_entry.h), and
 *                         main gets argc, argv and envp
 *     another OS          no arguments; main's status is returned
 *
 *   With no OS and on UEFI main's argc and argv are args.h's (envp null).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>
#include <string.h> /* strlen, only where the no-OS runtime has it */

#include "float_env.h"
#include "vector_units.h"

/* What sets the main thread's register: 0 nobody (an x86 OS), 1 this
 * file, 2 thread_rt.c. On UEFI, uefi_rt.c does what this file would. */
#if defined(__kairo_no_thread_register__)
#define OS_FREE_TLS 0
#elif defined(__KAIRO_SYSTEM_STATIC_HEAP__)
#define OS_FREE_TLS 2
#else
#define OS_FREE_TLS 1
#if !defined(__UEFI__)
#define OS_TLS_TEMPLATE
#endif
#endif

#include "start_tls.h"

#if defined(__UEFI__)

size_t os_uefi_free_start(void *image, void *system_table); /* uefi_rt.c */
size_t os_uefi_start(void *image, void *system_table);      /* uefi_start.c */

size_t os_free_start(void *image, void *system_table) {
#if OS_FREE_TLS == 2
    return os_uefi_start(image, system_table);
#else
    return os_uefi_free_start(image, system_table);
#endif
}

#else

#if OS_FREE_TLS == 0 && !defined(OS_TLS_HOSTED)
#error "free_start.c: a target with no OS sets its own thread register"
#endif
#if OS_FREE_TLS == 1 && (defined(__x86_64__) || defined(__i386__)) && defined(OS_TLS_HOSTED)
#error "free_start.c: on an x86 OS the thread register is the OS's: build with __kairo_no_thread_register__"
#endif

int main(int argc, char **argv, char **envp);

#if !defined(OS_TLS_HOSTED)
#include "args.h"
#endif

#if OS_FREE_TLS == 2
void os_thread_boot_block(unsigned char *mem); /* thread_rt.c */
void os_thread_shutdown(void);
#endif

#if !defined(OS_TLS_HOSTED)
__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len);
#if defined(__x86_64__) || defined(__i386__)
void os_x86_faults_install(void);
#else
void os_trap_install(void);
#endif
#endif

/* The thread-local storage, the constructors, then main. */
static int os_free_run(int argc, char **argv, char **envp) {
#if !defined(OS_TLS_HOSTED)
    os_float_env_default();
#if defined(__x86_64__) || defined(__i386__)
    os_x86_faults_install();
#else
    os_trap_install();
#endif
#endif
#if OS_FREE_TLS
    extern unsigned char __kairo_tls_block[], __kairo_tls_block_end[];
    size_t n = (size_t)(__kairo_tls_block_end - __kairo_tls_block);
    os_tls_image(&os_tls);
#if OS_FREE_TLS == 2
    const char *why = n < os_tls_block_size() ? "kairo: the main thread's thread-local block is too small" : 0;
#else
    const char *why = os_tls_main_boot(__kairo_tls_block, n);
#endif
    if (why) {
#if defined(OS_TLS_HOSTED)
        __builtin_trap(); /* the driver's block is sized for every layout */
#else
        kairo_rt_crash((const unsigned char *)why, strlen(why));
#endif
    }
#if OS_FREE_TLS == 2
    os_thread_boot_block(__kairo_tls_block);
#endif
#endif
    os_run_ctors();
    int status = main(argc, argv, envp);
#if OS_FREE_TLS == 2
    /* every other thread stops with main */
    os_thread_shutdown();
#endif
    return status;
}

#if defined(__linux__)

/* The kernel's initial stack: argc, argv[0..argc-1], 0, envp[...], 0,
 * auxv (fs/binfmt_elf.c create_elf_tables). */
__attribute__((noreturn, used)) void os_free_start_c(uintptr_t *sp) {
    int    argc   = (int)sp[0];
    char **argv   = (char **)(sp + 1);
    int    status = os_free_run(argc, argv, argv + argc + 1);
    /* exit_group: linux.hh's raw syscall, which is C++ */
    for (;;) {
#if defined(__x86_64__)
        __asm__ volatile("syscall" ::"a"(231), "D"(status) : "rcx", "r11", "memory");
#elif defined(__i386__)
        __asm__ volatile("int $0x80" ::"a"(252), "b"(status) : "memory");
#elif defined(__aarch64__)
        register long x8 __asm__("x8") = 94;
        register long x0 __asm__("x0") = status;
        __asm__ volatile("svc 0" ::"r"(x8), "r"(x0) : "memory");
#elif defined(__riscv) || defined(__loongarch__)
        register long a7 __asm__("a7") = 94;
        register long a0 __asm__("a0") = status;
#if defined(__riscv)
        __asm__ volatile("ecall" ::"r"(a7), "r"(a0) : "memory");
#else
        __asm__ volatile("syscall 0" ::"r"(a7), "r"(a0) : "memory");
#endif
#else
#error "free_start.c: no exit for this Linux arch"
#endif
    }
}

#define OS_START_SYM "os_free_start"
#define OS_START_FN  "os_free_start_c"
#include "start_entry.h"
#undef OS_START_SYM
#undef OS_START_FN

#elif defined(OS_TLS_HOSTED)

int os_free_start(void) { return os_free_run(0, 0, 0); }

#elif defined(__i386__)

int os_free_start_c(uint32_t magic, uint32_t info) __attribute__((used));
int os_free_start_c(uint32_t magic, uint32_t info) {
#if !defined(__kairo_env_code16__)
    os_args_multiboot(&os_args_table, magic, info);
#else
    (void)magic;
    (void)info;
#endif
    return os_free_run(os_args_count(), os_args_vector(), 0);
}

/* SSE on before the first compiled code, then the C half with the
 * arguments as they came (legacy_start.cc does the same). */
__asm__(".text\n"
        ".globl os_free_start\n"
        "os_free_start:\n" OS_X86_SSE_ON "  jmp os_free_start_c\n");

#elif defined(__x86_64__)

int os_free_start(uint32_t magic, uint32_t info) {
    os_args_multiboot(&os_args_table, magic, info);
    return os_free_run(os_args_count(), os_args_vector(), 0);
}

#else

__attribute__((noreturn)) void os_virt_off(int status); /* virt_rt.c */

__attribute__((noreturn)) void os_free_start(uintptr_t a0, uintptr_t a1) {
    os_vector_units_on();
    os_args_fdt(&os_args_table, (const void *)os_fdt_of_virt(a0, a1));
    os_virt_off(os_free_run(os_args_count(), os_args_vector(), 0));
}

#endif

#endif /* !__UEFI__ */
