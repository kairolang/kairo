/* --- The Kairo Project -------------------- Lib/os/include/start_tls.h --- *
 *
 *   The main thread's thread-local storage on a target with no OS, shared by
 *   the scheduler (thread_rt.c) and the start code that sets the thread
 *   register itself (free_start.c, uefi_start.c under --freestanding): the
 *   image's TLS template, the layout of one thread's block, the thread
 *   register, and the static constructors.
 *
 *   Every thread, the main one included, has a block that holds its copy of
 *   the image's TLS template and whatever the target's access sequence reads
 *   through the thread register:
 *
 *     ELF, x86 (variant II)   the copy ends at TP, [TP] = TP. x86_64 keeps
 *                             TP in the FS base, i686 in the base of one GDT
 *                             descriptor that GS selects.
 *     ELF, riscv64 and loongarch64 (variant I)
 *                             the copy starts at tp.
 *     ELF, aarch64 (variant I) two reserved words at TP (TPIDR_EL0), then
 *                             the copy.
 *     COFF (UEFI x86_64, i686, aarch64)
 *                             a stand-in TEB: its self pointer and its
 *                             ThreadLocalStoragePointer, a one-slot array
 *                             naming the copy of the .tls section
 *                             (_tls_index is 0). x86_64 keeps it in the GS
 *                             base, i686 in a descriptor FS selects, aarch64
 *                             in x18, which UEFI firmware leaves alone (the
 *                             platform register of the Windows ABI).
 *     16-bit code             GS, a real-mode segment whose base is a
 *                             16-byte stub holding TP (thread_rt.c).
 *
 *   The template: ELF links get __kairo_tls_{start,data_end,end,align} from
 *   the driver (--defsym over .tdata and .tbss, which the two anchors below
 *   keep in every link); COFF links bound .tls with _tls_start and _tls_end,
 *   and lld writes the section's alignment into _tls_used.
 *
 *   The file that defines OS_TLS_TEMPLATE before including this owns what a
 *   link holds once: the ELF anchors, and COFF's _tls_index, .tls bounds and
 *   directory. That is thread_rt.c where it is linked, else the start code
 *   that sets the register itself; never both in one link.
 *
 *   Every function is static: each includer has its own copy of the state
 *   (os_tls, the firmware's register, i686's GDT copy), and only one of
 *   them sets the register in a link.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#ifndef KAIRO_OS_START_TLS_H
#define KAIRO_OS_START_TLS_H

#include <stddef.h>
#include <stdint.h>

#define OS_W      sizeof(void *)
#define OS_TLS_FN __attribute__((unused)) static

/* A program on an OS, built --freestanding: user mode, no firmware to give
 * the register back to, no os runtime (nolibc_rt.c). */
#if defined(__linux__) || defined(__APPLE__) || defined(_WIN32) || defined(__FreeBSD__) || defined(__NetBSD__)
#define OS_TLS_HOSTED 1
#endif

OS_TLS_FN size_t os_round(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

/* Byte copy and fill of our own: a --freestanding program on an OS links no
 * C library, so no memcpy or memset exists; no_builtin keeps clang from
 * turning the loops back into those calls, and only holds where the loop
 * stays in its own function (noinline). */
__attribute__((noinline, no_builtin("memcpy", "memset"))) OS_TLS_FN void os_tls_copy(void *to, const void *from, size_t n) {
    unsigned char       *d = (unsigned char *)to;
    const unsigned char *s = (const unsigned char *)from;
    for (size_t i = 0; i < n; ++i) {
        d[i] = s[i];
    }
}

__attribute__((noinline, no_builtin("memcpy", "memset"))) OS_TLS_FN void os_tls_zero(void *to, size_t n) {
    unsigned char *d = (unsigned char *)to;
    for (size_t i = 0; i < n; ++i) {
        d[i] = 0;
    }
}

/* --- the template -------------------------------------------------------- */

struct os_tls_image {
    const unsigned char *init;   /* the initialized part */
    size_t               filesz; /* its size */
    size_t               memsz;  /* with the zero-filled part */
    size_t               align;  /* a power of two, at least a word */
    size_t               mis;    /* the template's address modulo align */
};

#if defined(__ELF__)

#if defined(OS_TLS_TEMPLATE)
/* One initialized and one zero-filled thread-local of the runtime's own, so
 * .tdata and .tbss exist in every link and the driver's --defsym over them
 * resolves. */
__attribute__((used, retain)) __thread unsigned char os_tls_anchor_data = 1;
__attribute__((used, retain)) __thread unsigned char os_tls_anchor_bss;
#endif

/* Weak (OS_TLS_WEAK_BOUNDS) in start code a driver may link without them:
 * the bounds then read as null and the start code sets no register. */
#if defined(OS_TLS_WEAK_BOUNDS)
#define OS_TLS_BOUND __attribute__((weak))
#else
#define OS_TLS_BOUND
#endif
extern const unsigned char __kairo_tls_start[] OS_TLS_BOUND;
extern const unsigned char __kairo_tls_data_end[] OS_TLS_BOUND;
extern const unsigned char __kairo_tls_end[] OS_TLS_BOUND;
extern const unsigned char __kairo_tls_align[] OS_TLS_BOUND; /* the value is the address */

OS_TLS_FN void os_tls_image(struct os_tls_image *t) {
    t->init   = __kairo_tls_start;
    t->filesz = (size_t)(__kairo_tls_data_end - __kairo_tls_start);
    t->memsz  = (size_t)(__kairo_tls_end - __kairo_tls_start);
#if defined(__riscv) && !defined(__UEFI__) && !defined(__linux__)
    /* an absolute symbol: medany's PC-relative reach from the virt board's
     * RAM at 2 GiB does not get to it */
    uintptr_t align;
    __asm__("lui %0, %%hi(__kairo_tls_align)\n  addi %0, %0, %%lo(__kairo_tls_align)" : "=r"(align));
    t->align = (size_t)align;
#else
    t->align  = (size_t)(uintptr_t)__kairo_tls_align;
#endif
    if (t->align < OS_W) {
        t->align = OS_W;
    }
    t->mis = (uintptr_t)__kairo_tls_start & (t->align - 1);
}

#else /* COFF */

struct os_tls_directory {
    uintptr_t start, end, index, callbacks;
    uint32_t  zero_fill, characteristics;
};

#if defined(OS_TLS_TEMPLATE)
/* What MinGW's tlssup.c defines: the linker sorts .tls$<suffix> pieces by
 * name after .tls, so the two bytes bound every thread-local, and the
 * directory gives lld a place to write the section's alignment
 * (IMAGE_SCN_ALIGN_* in Characteristics). Firmware reads none of it. */
unsigned int _tls_index = 0;
__attribute__((section(".tls"), used)) char _tls_start = 0;
__attribute__((section(".tls$ZZZ"), used)) char _tls_end = 0;

static void *os_tls_callbacks[1] __attribute__((used));

__attribute__((used, section(".rdata$T"))) const struct os_tls_directory _tls_used = {
    (uintptr_t)&_tls_start, (uintptr_t)&_tls_end, (uintptr_t)&_tls_index, (uintptr_t)os_tls_callbacks, 0, 0,
};
#else
extern char                          _tls_start;
extern char                          _tls_end;
extern const struct os_tls_directory _tls_used;
#endif

OS_TLS_FN void os_tls_image(struct os_tls_image *t) {
    const volatile struct os_tls_directory *d = &_tls_used; /* lld writes it after the compiler saw it */
    t->init   = (const unsigned char *)&_tls_start;
    t->filesz = (size_t)(&_tls_end - &_tls_start);
    t->memsz  = t->filesz;
    t->align  = OS_W;
    uint32_t n = (d->characteristics >> 20) & 0xF;
    if (n && ((size_t)1 << (n - 1)) > t->align) {
        t->align = (size_t)1 << (n - 1);
    }
    t->mis = 0; /* access is relative to the section's start */
}

#endif

static struct os_tls_image os_tls;

/* --- blocks -------------------------------------------------------------- */

/* The stand-in TEB of a COFF target: offsets of the Windows TEB the access
 * sequence and debuggers read. */
#if defined(__x86_64__) || defined(__aarch64__)
#define OS_TEB_SIZE 0x60
#define OS_TEB_USER 0x28 /* ArbitraryUserPointer: the thread's record */
#define OS_TEB_SELF 0x30
#define OS_TEB_TLSP 0x58
#else
#define OS_TEB_SIZE 0x40
#define OS_TEB_USER 0x14
#define OS_TEB_SELF 0x18
#define OS_TEB_TLSP 0x2C
#endif

/* Bytes and alignment of one block, from any address: the slack for the
 * rounding is in the size. The block the driver reserves for the main
 * thread, round_up(memsz, A) + 2 * A + 32 bytes at A = max(align, 16), is
 * at least this on every layout. */
OS_TLS_FN size_t os_tls_block_size(void) {
#if defined(__ELF__) && (defined(__x86_64__) || defined(__i386__))
    /* slack to place the copy, the copy, then the TCB at TP */
    return os_tls.align + os_round(os_tls.memsz, os_tls.align) + 2 * OS_W;
#elif defined(__ELF__) && defined(__aarch64__)
    /* the record's word and its pad below tp, the TCB's two words, the pad
     * that puts the copy congruent to the template, then the copy */
    return 2 * OS_W + os_tls.align + 2 * OS_W + os_tls.align + os_tls.memsz;
#elif defined(__ELF__)
    /* the record's word and its pad below tp, then the copy */
    return 2 * OS_W + os_tls.align + os_tls.mis + os_tls.memsz;
#else
    /* TEB, the slot array, then the copy */
    return os_round(OS_TEB_SIZE + OS_W, os_tls.align) + os_tls.align + os_tls.memsz;
#endif
}

OS_TLS_FN size_t os_tls_block_align(void) { return os_tls.align > 64 ? os_tls.align : 64; }

/* Fills the block at mem (os_tls_block_size bytes) and returns what goes
 * in the thread register. */
OS_TLS_FN void *os_tls_block_init(unsigned char *mem) {
#if defined(__ELF__) && (defined(__x86_64__) || defined(__i386__))
    /* the copy sits congruent to the template modulo align, and TP follows
     * it as lld computes TP-relative offsets for variant II */
    uintptr_t copy = os_round((uintptr_t)mem, os_tls.align) + os_tls.mis;
    uintptr_t tp   = copy + os_tls.memsz + ((-(uintptr_t)os_tls.init - os_tls.memsz) & (os_tls.align - 1));
    os_tls_copy((void *)copy, os_tls.init, os_tls.filesz);
    os_tls_zero((void *)(copy + os_tls.filesz), os_tls.memsz - os_tls.filesz);
    ((uintptr_t *)tp)[0] = tp;
    ((uintptr_t *)tp)[1] = 0;
    return (void *)tp;
#elif defined(__ELF__)
    uintptr_t tp = os_round((uintptr_t)mem + 2 * OS_W, os_tls.align);
#if defined(__aarch64__)
    /* where lld puts TP + 0: past the TCB, congruent to the template */
    uintptr_t copy       = tp + 2 * OS_W + ((os_tls.mis - 2 * OS_W) & (os_tls.align - 1));
    ((uintptr_t *)tp)[0] = 0;
    ((uintptr_t *)tp)[1] = 0;
#else
    uintptr_t copy = tp + os_tls.mis;
#endif
    os_tls_copy((void *)copy, os_tls.init, os_tls.filesz);
    os_tls_zero((void *)(copy + os_tls.filesz), os_tls.memsz - os_tls.filesz);
    ((uintptr_t *)tp)[-1] = 0;
    return (void *)tp;
#else
    unsigned char *teb  = mem;
    void         **slot = (void **)(teb + OS_TEB_SIZE);
    unsigned char *copy = (unsigned char *)os_round((uintptr_t)(teb + OS_TEB_SIZE + OS_W), os_tls.align);
    os_tls_zero(teb, OS_TEB_SIZE);
    *(void **)(teb + OS_TEB_SELF) = teb;
    *(void ***)(teb + OS_TEB_TLSP) = slot;
    slot[0]                        = copy;
    os_tls_copy(copy, os_tls.init, os_tls.memsz);
    return teb;
#endif
}

/* --- the thread register ------------------------------------------------- */

#if defined(__x86_64__) || defined(__i386__)
OS_TLS_FN inline void os_wrmsr(uint32_t msr, uint64_t v) {
    __asm__ volatile("wrmsr" ::"c"(msr), "a"((uint32_t)v), "d"((uint32_t)(v >> 32)) : "memory");
}
OS_TLS_FN inline uint64_t os_rdmsr(uint32_t msr) {
    uint32_t lo, hi;
    __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(msr));
    return lo | (uint64_t)hi << 32;
}
#endif

#if defined(__i386__) && !defined(__kairo_env_code16__)

/* i686: a copy of the GDT with one more descriptor, a flat data segment
 * whose base is TP; GS (ELF) or FS (COFF) selects it. A copy, so every
 * selector already loaded means what it meant. Rewriting the base takes
 * a reload of the segment register, which reads the descriptor again. */
struct __attribute__((packed)) os_dtr {
    uint16_t limit;
    uint32_t base;
};

static uint64_t     *os_tls_gdt;
static uint16_t      os_tls_sel;
static struct os_dtr os_fw_gdtr; /* what the image found, put back on return */
static uint16_t      os_fw_seg;

OS_TLS_FN uint64_t os_data_desc(uint32_t base) {
    /* flat 4 GiB, writable data, present, DPL 0, 32-bit, 4 KiB granular */
    return 0xFFFFull | (uint64_t)(base & 0xFFFFFF) << 16 | 0x92ull << 40 | 0xCFull << 48 | (uint64_t)(base >> 24) << 56;
}

OS_TLS_FN void os_tls_seg_load(uint16_t sel) {
#if defined(__ELF__)
    __asm__ volatile("movw %0, %%gs" ::"r"(sel) : "memory");
#else
    __asm__ volatile("movw %0, %%fs" ::"r"(sel) : "memory");
#endif
}

/* The copy, in what get returns for a byte count (16-byte aligned, or
 * null). 0 when the table cannot grow by one descriptor or get gives
 * nothing. */
OS_TLS_FN int os_tls_seg_init(uint64_t *(*get)(size_t bytes)) {
    struct os_dtr g;
    __asm__ volatile("sgdt %0" : "=m"(g));
#if defined(__ELF__)
    __asm__ volatile("movw %%gs, %0" : "=r"(os_fw_seg));
#else
    __asm__ volatile("movw %%fs, %0" : "=r"(os_fw_seg));
#endif
    os_fw_gdtr = g;
    size_t old = (size_t)g.limit + 1;
    if (old % 8 || old + 8 > 0x10000) {
        return 0;
    }
    uint64_t *t = get(old + 8);
    if (!t) {
        return 0;
    }
    os_tls_copy(t, (const void *)(uintptr_t)g.base, old);
    t[old / 8]       = os_data_desc(0);
    struct os_dtr ng = {(uint16_t)(old + 8 - 1), (uint32_t)(uintptr_t)t};
    __asm__ volatile("lgdt %0" ::"m"(ng) : "memory");
    os_tls_gdt = t;
    os_tls_sel = (uint16_t)old;
    return 1;
}

#endif

/* Points the thread register at tp. */
OS_TLS_FN void os_tls_set(void *tp) {
#if defined(__x86_64__) && defined(__ELF__)
    os_wrmsr(0xC0000100, (uintptr_t)tp); /* IA32_FS_BASE */
#elif defined(__x86_64__)
    os_wrmsr(0xC0000101, (uintptr_t)tp); /* IA32_GS_BASE */
#elif defined(__kairo_env_code16__)
    /* tp is the thread's 16-byte stub, below 1 MiB (thread_rt.c's 16-bit notes) */
    __asm__ volatile("movw %0, %%gs" ::"r"((uint16_t)((uintptr_t)tp >> 4)) : "memory");
#elif defined(__i386__)
    /* the table this core has loaded: each core has a copy of the GDT
     * (thread_rt.c's scheduler), every copy with the descriptor at
     * os_tls_sel */
    struct os_dtr g;
    __asm__ volatile("sgdt %0" : "=m"(g));
    ((uint64_t *)(uintptr_t)g.base)[os_tls_sel / 8] = os_data_desc((uint32_t)(uintptr_t)tp);
    os_tls_seg_load(os_tls_sel);
#elif defined(__aarch64__) && defined(__ELF__)
    __asm__ volatile("msr tpidr_el0, %0" ::"r"(tp) : "memory");
#elif defined(__aarch64__)
    __asm__ volatile("mov x18, %0" ::"r"(tp) : "memory");
#elif defined(__riscv)
    __asm__ volatile("mv tp, %0" ::"r"(tp) : "memory");
#elif defined(__loongarch__)
    __asm__ volatile("move $tp, %0" ::"r"(tp) : "memory");
#else
#error "start_tls.h: no thread register for this architecture"
#endif
}

/* --- the main thread ----------------------------------------------------- */

/* The firmware's or the loader's register, put back before a UEFI image
 * returns (os_tls_fw_put). */
__attribute__((unused)) static void *os_fw_tp;

/* Keeps what os_tls_set changes; on i686 also gives the image its GDT copy,
 * in memory from get. 0 when the GDT cannot be extended. */
OS_TLS_FN int os_tls_fw_keep(uint64_t *(*get)(size_t bytes)) {
    (void)get;
#if defined(__x86_64__) && defined(__ELF__)
    os_fw_tp = (void *)(uintptr_t)os_rdmsr(0xC0000100);
#elif defined(__x86_64__)
    os_fw_tp = (void *)(uintptr_t)os_rdmsr(0xC0000101);
#elif defined(__kairo_env_code16__)
    /* nothing to keep: no firmware runs after the program */
#elif defined(__i386__)
    return os_tls_seg_init(get);
#elif defined(__aarch64__) && defined(__ELF__)
    __asm__ volatile("mrs %0, tpidr_el0" : "=r"(os_fw_tp));
#elif defined(__aarch64__)
    __asm__ volatile("mov %0, x18" : "=r"(os_fw_tp));
#elif defined(__riscv)
    __asm__ volatile("mv %0, tp" : "=r"(os_fw_tp));
#elif defined(__loongarch__)
    __asm__ volatile("move %0, $tp" : "=r"(os_fw_tp));
#endif
    return 1;
}

/* Puts back what os_tls_fw_keep kept. */
OS_TLS_FN void os_tls_fw_put(void) {
#if defined(__x86_64__) && defined(__ELF__)
    os_wrmsr(0xC0000100, (uintptr_t)os_fw_tp);
#elif defined(__x86_64__)
    os_wrmsr(0xC0000101, (uintptr_t)os_fw_tp);
#elif defined(__kairo_env_code16__)
#elif defined(__i386__)
    if (os_tls_gdt) {
        __asm__ volatile("lgdt %0" ::"m"(os_fw_gdtr) : "memory");
        os_tls_seg_load(os_fw_seg);
    }
#elif defined(__aarch64__) && defined(__ELF__)
    __asm__ volatile("msr tpidr_el0, %0" ::"r"(os_fw_tp) : "memory");
#elif defined(__aarch64__)
    __asm__ volatile("mov x18, %0" ::"r"(os_fw_tp) : "memory");
#elif defined(__riscv)
    __asm__ volatile("mv tp, %0" ::"r"(os_fw_tp) : "memory");
#elif defined(__loongarch__)
    __asm__ volatile("move $tp, %0" ::"r"(os_fw_tp) : "memory");
#endif
}

#if !defined(OS_TLS_HOSTED)
extern int os_tls_live; /* nolibc_rt.c: read by the crash gate */
#endif

/* Points the register at the main thread's block and says so to the crash
 * gate. */
OS_TLS_FN void os_tls_main_set(void *tp) {
    os_tls_set(tp);
#if !defined(OS_TLS_HOSTED)
    __atomic_store_n(&os_tls_live, 1, __ATOMIC_RELEASE);
#endif
}

/* Once, and only after os_tls_main_set: puts the firmware's register back. */
OS_TLS_FN void os_tls_main_undo(void) {
#if !defined(OS_TLS_HOSTED)
    if (!__atomic_exchange_n(&os_tls_live, 0, __ATOMIC_ACQ_REL)) {
        return;
    }
#endif
    os_tls_fw_put();
}

/* The main thread's register value for its block at mem (os_tls_block_size
 * bytes): the block's TP, or in 16-bit code a stub naming it. */
OS_TLS_FN void *os_tls_main_tp(unsigned char *mem) {
#if defined(__kairo_env_code16__)
    static uintptr_t os_main_stub[4] __attribute__((aligned(16)));
    os_main_stub[0] = (uintptr_t)os_tls_block_init(mem);
    return os_main_stub;
#else
    return os_tls_block_init(mem);
#endif
}

/* The GDT copy of start code with no heap: the tables firmware and loaders
 * leave hold a few descriptors. */
#if defined(__i386__) && !defined(__kairo_env_code16__)
OS_TLS_FN uint64_t *os_tls_static_gdt(size_t bytes) {
    static uint64_t t[64] __attribute__((aligned(16)));
    return bytes <= sizeof t ? t : 0;
}
#else
#define os_tls_static_gdt 0
#endif

/* The main thread's thread-local storage in start code with no scheduler,
 * in the block at mem of n bytes: os_tls_image first. Null, or why not. */
OS_TLS_FN const char *os_tls_main_boot(unsigned char *mem, size_t n) {
    if (!mem || n < os_tls_block_size()) {
        return "kairo: the main thread's thread-local block is too small";
    }
    if (!os_tls_fw_keep(os_tls_static_gdt)) {
        return "kairo: thread-local storage: the GDT cannot be extended";
    }
    os_tls_main_set(os_tls_main_tp(mem));
    return 0;
}

/* --- static constructors ------------------------------------------------- */

/* Runs the image's static constructors, since no loader does: .init_array
 * on ELF (bounded by the linker; weak, so an image with none links), .ctors
 * on a GNU-environment PE image as the linker lays it out: a -1 word, the
 * constructors in reverse order of priority, a null word. */
typedef void (*os_ctor)(void);
#if defined(__ELF__)
extern os_ctor __init_array_start[] __attribute__((weak));
extern os_ctor __init_array_end[] __attribute__((weak));

OS_TLS_FN void os_run_ctors(void) {
    if (__init_array_start) {
        for (os_ctor *f = __init_array_start; f != __init_array_end; ++f) {
            (*f)();
        }
    }
}
#else
extern os_ctor __CTOR_LIST__[];

OS_TLS_FN void os_run_ctors(void) {
    size_t n = 0;
    while (__CTOR_LIST__[n + 1]) {
        ++n;
    }
    for (; n >= 1; --n) {
        __CTOR_LIST__[n]();
    }
}
#endif

#endif /* KAIRO_OS_START_TLS_H */
