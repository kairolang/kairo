/* --- The Kairo Project ------------------- Lib/os/include/thread_rt.c --- *
 *
 *   Threads on a target with no OS (UEFI, x86 with no OS, QEMU's virt board
 *   on aarch64 and riscv64): thread-local
 *   storage and the thread register, the C library's thread pieces
 *   (nolibc/pthread.h, thread_local destructors), and the scheduler
 *   sys::osthread and sys::sync run on (see "the scheduler" below).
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
 *
 *   The template: ELF links get __kairo_tls_{start,data_end,end,align} from
 *   the driver (--defsym over .tdata and .tbss, which the two anchors below
 *   keep in every link); COFF links bound .tls with _tls_start and _tls_end,
 *   and lld writes the section's alignment into _tls_used.
 *
 *   os_thread_boot gives the main thread its block before the static
 *   constructors run; os_thread_boot_undo puts the firmware's thread
 *   register back before a UEFI image returns.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "rt/crash.h"

/* 16-bit code (i686-unknown-none-code16, a flat image: DS = ES = SS = 0,
 * the code in a segment of its own, unreal mode) runs the same scheduler,
 * with what real mode asks for:
 *   - a thread's stack lies below 64 KiB, since a real-mode interrupt
 *     pushes at SS:SP: it comes from the memory between .bss and the 8 KiB
 *     under the stack top the link keeps for the main thread (os_low_*),
 *     and the thread's record, vector area and TLS block from the heap;
 *   - the thread register is GS, a real-mode segment whose base, GS * 16,
 *     is a 16-byte stub at the stack's top holding TP and the record: the
 *     two words %gs:0 and %gs:4 read;
 *   - the boot core's tick is the BIOS's timer (IRQ 0, 18.2 Hz), whose
 *     vector is chained, and other cores' local APIC timers (x2APIC, through
 *     MSRs) run at the same rate; the quantum is one tick;
 *   - an interrupt never switches out of code that is not the program's
 *     (the BIOS, mid-call), whose stack and segments may be its own;
 *   - every function is general-regs-only, so no compiled code between an
 *     interrupt and a switch touches vector state, which the switch saves:
 *     the interrupt entry saves none, and a 1 KiB stack holds a frame.
 *   - BIOS calls (legacy.hh) run one at a time and on the boot core, which
 *     the BIOS's own interrupts reach (os_bios_enter). */
#if defined(__kairo_env_code16__)
#define OS_CODE16 1
#pragma clang attribute push(__attribute__((target("general-regs-only"))), apply_to = function)
/* The scheduler's code is linked only into a program that starts a thread:
 * 64 KiB of code in all, and a program with one thread pays for TLS alone.
 * The entries every program links (the crash path, exit, waits and sleeps,
 * BIOS calls) reach the scheduler through these, which os_sched_start
 * fills, and each returns before the scheduler started. Not yet filled they
 * spin: one thread waiting on itself. A new entry of that kind is a
 * `_run` function, a line in OS_COLD_LIST and a declaration here. */
static void os_cold_none(void) {
    for (;;) {
        __asm__ volatile("pause");
    }
}
#define OS_COLD_LIST(X)                                                                                         \
    X(os_thread_wait_run) X(os_thread_wake_run) X(os_thread_sleep_ns_run) X(os_thread_clock_ms_run)            \
    X(os_thread_crash_park_run) X(os_thread_crash_stop_run) X(os_thread_shutdown_run) X(os_bios_enter_run)     \
    X(os_bios_leave_run) X(kairo_rt_heap_take_run) X(kairo_rt_heap_give_run) X(kairo_rt_heap_crash_keep_run) \
    X(os_schedule) X(os_stop_others) X(os_timer_stop)
#define OS_COLD_SLOT(f) static void *os_cold_##f = (void *)os_cold_none;
OS_COLD_LIST(OS_COLD_SLOT)
#define OS_COLD(f)      ((__typeof__(&f))os_cold_##f)
#define OS_COLD_FILL(f) os_cold_##f = (void *)f;
/* defined further down, where the scheduler's code is */
static void     os_thread_sleep_ns_run(uint64_t ns);
static uint64_t os_thread_clock_ms_run(void);
static int      os_thread_crash_park_run(void);
static void     os_thread_crash_stop_run(void);
static void     os_thread_shutdown_run(void);
static void     os_bios_enter_run(void);
static void     os_bios_leave_run(void);
void            kairo_rt_heap_take_run(void); /* rt/heap_lock.h, in nolibc_rt.c */
void            kairo_rt_heap_give_run(void);
void            kairo_rt_heap_crash_keep_run(void);
#else
#define OS_COLD(f) f
#endif

unsigned char *kairo_static_heap_alloc(size_t size, size_t align);
void          *mi_malloc(size_t size);
void           mi_free(void *p);
__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len);
__attribute__((noreturn)) void os_fault(const unsigned char *msg, size_t len, int sig);
void kairo_rt_crash_enter(void);

#define OS_W sizeof(void *)

static size_t os_round(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

__attribute__((noreturn, cold)) static void os_thr_die(const char *msg) {
    kairo_rt_crash((const unsigned char *)msg, strlen(msg));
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

/* One initialized and one zero-filled thread-local of the runtime's own, so
 * .tdata and .tbss exist in every link and the driver's --defsym over them
 * resolves. */
__attribute__((used, retain)) __thread unsigned char os_tls_anchor_data = 1;
__attribute__((used, retain)) __thread unsigned char os_tls_anchor_bss;

extern const unsigned char __kairo_tls_start[];
extern const unsigned char __kairo_tls_data_end[];
extern const unsigned char __kairo_tls_end[];
extern const unsigned char __kairo_tls_align[]; /* the value is the address */

static void os_tls_image(struct os_tls_image *t) {
    t->init   = __kairo_tls_start;
    t->filesz = (size_t)(__kairo_tls_data_end - __kairo_tls_start);
    t->memsz  = (size_t)(__kairo_tls_end - __kairo_tls_start);
#if defined(__riscv) && !defined(__UEFI__)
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

/* What MinGW's tlssup.c defines: the linker sorts .tls$<suffix> pieces by
 * name after .tls, so the two bytes bound every thread-local, and the
 * directory gives lld a place to write the section's alignment
 * (IMAGE_SCN_ALIGN_* in Characteristics). Firmware reads none of it. */
unsigned int _tls_index = 0;
__attribute__((section(".tls"), used)) char _tls_start = 0;
__attribute__((section(".tls$ZZZ"), used)) char _tls_end = 0;

static void *os_tls_callbacks[1] __attribute__((used));

struct os_tls_directory {
    uintptr_t start, end, index, callbacks;
    uint32_t  zero_fill, characteristics;
};
__attribute__((used, section(".rdata$T"))) const struct os_tls_directory _tls_used = {
    (uintptr_t)&_tls_start, (uintptr_t)&_tls_end, (uintptr_t)&_tls_index, (uintptr_t)os_tls_callbacks, 0, 0,
};

static void os_tls_image(struct os_tls_image *t) {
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
#define OS_TEB_SIZE  0x60
#define OS_TEB_USER  0x28 /* ArbitraryUserPointer: the thread's record */
#define OS_TEB_SELF  0x30
#define OS_TEB_TLSP  0x58
#else
#define OS_TEB_SIZE  0x40
#define OS_TEB_USER  0x14
#define OS_TEB_SELF  0x18
#define OS_TEB_TLSP  0x2C
#endif

/* Bytes and alignment of one block. */
size_t os_tls_block_size(void) {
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

size_t os_tls_block_align(void) { return os_tls.align > 64 ? os_tls.align : 64; }

/* Fills the block at `mem` (os_tls_block_size bytes, os_tls_block_align
 * aligned) and returns what goes in the thread register. */
void *os_tls_block_init(unsigned char *mem) {
#if defined(__ELF__) && (defined(__x86_64__) || defined(__i386__))
    /* the copy sits congruent to the template modulo align, and TP follows
     * it as lld computes TP-relative offsets for variant II */
    uintptr_t copy = os_round((uintptr_t)mem, os_tls.align) + os_tls.mis;
    uintptr_t tp   = copy + os_tls.memsz + ((-(uintptr_t)os_tls.init - os_tls.memsz) & (os_tls.align - 1));
    memcpy((void *)copy, os_tls.init, os_tls.filesz);
    memset((void *)(copy + os_tls.filesz), 0, os_tls.memsz - os_tls.filesz);
    ((uintptr_t *)tp)[0] = tp;
    ((uintptr_t *)tp)[1] = 0;
    return (void *)tp;
#elif defined(__ELF__)
    uintptr_t tp = os_round((uintptr_t)mem + 2 * OS_W, os_tls.align);
#if defined(__aarch64__)
    /* where lld puts TP + 0: past the TCB, congruent to the template */
    uintptr_t copy                 = tp + 2 * OS_W + ((os_tls.mis - 2 * OS_W) & (os_tls.align - 1));
    ((uintptr_t *)tp)[0]           = 0;
    ((uintptr_t *)tp)[1]           = 0;
#else
    uintptr_t copy = tp + os_tls.mis;
#endif
    memcpy((void *)copy, os_tls.init, os_tls.filesz);
    memset((void *)(copy + os_tls.filesz), 0, os_tls.memsz - os_tls.filesz);
    ((uintptr_t *)tp)[-1] = 0;
    return (void *)tp;
#else
    unsigned char *teb  = mem;
    void         **slot = (void **)(teb + OS_TEB_SIZE);
    unsigned char *copy = (unsigned char *)os_round((uintptr_t)(teb + OS_TEB_SIZE + OS_W), os_tls.align);
    memset(teb, 0, OS_TEB_SIZE);
    *(void **)(teb + OS_TEB_SELF) = teb;
    *(void ***)(teb + OS_TEB_TLSP) = slot;
    slot[0]                        = copy;
    memcpy(copy, os_tls.init, os_tls.memsz);
    return teb;
#endif
}

/* The word of a block that names its thread's record (struct os_thr):
 * [TP + W] under variant II, the TEB's ArbitraryUserPointer, the word below
 * tp under variant I. */
__attribute__((unused)) static void **os_self_slot(void *tp) {
#if defined(__ELF__) && (defined(__x86_64__) || defined(__i386__))
    return (void **)tp + 1;
#elif defined(__ELF__)
    return (void **)tp - 1;
#else
    return (void **)((unsigned char *)tp + OS_TEB_USER);
#endif
}

/* The calling thread's record: one load through the thread register. */
__attribute__((unused)) static inline void *os_self_raw(void) {
    void *r;
#if defined(__x86_64__) && defined(__ELF__)
    __asm__ volatile("movq %%fs:8, %0" : "=r"(r));
#elif defined(__x86_64__)
    __asm__ volatile("movq %%gs:0x28, %0" : "=r"(r));
#elif defined(__i386__) && defined(__ELF__)
    __asm__ volatile("movl %%gs:4, %0" : "=r"(r));
#elif defined(__i386__)
    __asm__ volatile("movl %%fs:0x14, %0" : "=r"(r));
#elif defined(__aarch64__) && defined(__ELF__)
    __asm__ volatile("mrs %0, tpidr_el0\n  ldr %0, [%0, #-8]" : "=r"(r));
#elif defined(__aarch64__)
    __asm__ volatile("ldr %0, [x18, #0x28]" : "=r"(r));
#elif defined(__riscv)
    __asm__ volatile("ld %0, -8(tp)" : "=r"(r));
#elif defined(__loongarch__)
    __asm__ volatile("ld.d %0, $tp, -8" : "=r"(r));
#endif
    return r;
}

/* --- the thread register ------------------------------------------------- */

#if defined(__x86_64__) || defined(__i386__)
__attribute__((unused)) static inline void os_wrmsr(uint32_t msr, uint64_t v) {
    __asm__ volatile("wrmsr" ::"c"(msr), "a"((uint32_t)v), "d"((uint32_t)(v >> 32)) : "memory");
}
__attribute__((unused)) static inline uint64_t os_rdmsr(uint32_t msr) {
    uint32_t lo, hi;
    __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(msr));
    return lo | (uint64_t)hi << 32;
}
#endif

#if defined(__i386__) && !defined(OS_CODE16)

/* i686: a copy of the GDT with one more descriptor, a flat data segment
 * whose base is TP; GS (ELF) or FS (COFF) selects it. A copy, so every
 * selector already loaded means what it meant. Rewriting the base takes
 * a reload of the segment register, which reads the descriptor again. */
struct __attribute__((packed)) os_dtr {
    uint16_t limit;
    uint32_t base;
};

static uint64_t *os_tls_gdt;
static uint16_t  os_tls_sel;
static struct os_dtr os_fw_gdtr; /* what the image found, put back on return */
static uint16_t      os_fw_seg;

static uint64_t os_data_desc(uint32_t base) {
    /* flat 4 GiB, writable data, present, DPL 0, 32-bit, 4 KiB granular */
    return 0xFFFFull | (uint64_t)(base & 0xFFFFFF) << 16 | 0x92ull << 40 | 0xCFull << 48 | (uint64_t)(base >> 24) << 56;
}

static void os_tls_seg_load(uint16_t sel) {
#if defined(__ELF__)
    __asm__ volatile("movw %0, %%gs" ::"r"(sel) : "memory");
#else
    __asm__ volatile("movw %0, %%fs" ::"r"(sel) : "memory");
#endif
}

static int os_tls_seg_init(void) {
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
    uint64_t *t = (uint64_t *)kairo_static_heap_alloc(old + 8, 16);
    if (!t) {
        return 0;
    }
    memcpy(t, (const void *)(uintptr_t)g.base, old);
    t[old / 8]       = os_data_desc(0);
    struct os_dtr ng = {(uint16_t)(old + 8 - 1), (uint32_t)(uintptr_t)t};
    __asm__ volatile("lgdt %0" ::"m"(ng) : "memory");
    os_tls_gdt = t;
    os_tls_sel = (uint16_t)old;
    return 1;
}

#endif

/* Points the thread register at `tp`. */
void os_tls_set(void *tp) {
#if defined(__x86_64__) && defined(__ELF__)
    os_wrmsr(0xC0000100, (uintptr_t)tp); /* IA32_FS_BASE */
#elif defined(__x86_64__)
    os_wrmsr(0xC0000101, (uintptr_t)tp); /* IA32_GS_BASE */
#elif defined(OS_CODE16)
    /* `tp` is the thread's 16-byte stub, below 1 MiB (see the 16-bit notes) */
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
#error "thread_rt.c: no thread register for this architecture"
#endif
}

/* --- thread-local destructors -------------------------------------------- */

/* The Itanium ABI's registration of a thread_local's destructor: kept per
 * thread, newest first, and run by os_tls_run_dtors when the thread ends.
 * The main thread's never run, as static destructors never do here: nothing
 * runs after the program. */
struct os_tls_dtor {
    void (*fn)(void *);
    void               *obj;
    struct os_tls_dtor *next;
};
static __thread struct os_tls_dtor *os_tls_dtors;

int __cxa_thread_atexit(void (*fn)(void *), void *obj, void *dso) {
    (void)dso;
    struct os_tls_dtor *d = (struct os_tls_dtor *)malloc(sizeof *d);
    if (!d) {
        return -1;
    }
    d->fn        = fn;
    d->obj       = obj;
    d->next      = os_tls_dtors;
    os_tls_dtors = d;
    return 0;
}

/* --- nolibc/pthread.h ------------------------------------------------------ */

#include <pthread.h>

int  os_thread_wait(const uint32_t *addr, uint32_t expected, uint64_t timeout_ns, int has_timeout);
void os_thread_wake(const uint32_t *addr, int all);

/* Drepper's three-state mutex ("Futexes Are Tricky", mutex3): a waiter
 * sleeps only after it has marked the word contended, so an unlock that
 * saw no contention never needs to wake anyone. */
int pthread_mutex_init(pthread_mutex_t *m, const pthread_mutexattr_t *a) {
    (void)a;
    m->word = 0;
    return 0;
}

int pthread_mutex_destroy(pthread_mutex_t *m) { return m->word ? 16 /* EBUSY */ : 0; }

int pthread_mutex_lock(pthread_mutex_t *m) {
    unsigned int c = 0;
    if (__atomic_compare_exchange_n(&m->word, &c, 1, 0, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
        return 0;
    }
    if (c != 2) {
        c = __atomic_exchange_n(&m->word, 2, __ATOMIC_ACQUIRE);
    }
    while (c != 0) {
        os_thread_wait(&m->word, 2, 0, 0);
        c = __atomic_exchange_n(&m->word, 2, __ATOMIC_ACQUIRE);
    }
    return 0;
}

int pthread_mutex_trylock(pthread_mutex_t *m) {
    unsigned int c = 0;
    return __atomic_compare_exchange_n(&m->word, &c, 1, 0, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED) ? 0 : 16 /* EBUSY */;
}

int pthread_mutex_unlock(pthread_mutex_t *m) {
    if (__atomic_fetch_sub(&m->word, 1, __ATOMIC_RELEASE) != 1) {
        __atomic_store_n(&m->word, 0, __ATOMIC_RELEASE);
        os_thread_wake(&m->word, 0);
    }
    return 0;
}

/* Keys: a process-wide table of destructors, a per-thread array of values.
 * A key's number is its index plus one, so 0 is never a valid key. */
static struct {
    int  used;
    void (*dtor)(void *);
} os_keys[PTHREAD_KEYS_MAX];
static pthread_mutex_t os_keys_lock = PTHREAD_MUTEX_INITIALIZER;
static __thread void  *os_key_values[PTHREAD_KEYS_MAX];

int pthread_key_create(pthread_key_t *key, void (*dtor)(void *)) {
    pthread_mutex_lock(&os_keys_lock);
    for (unsigned int i = 0; i < PTHREAD_KEYS_MAX; ++i) {
        if (!os_keys[i].used) {
            os_keys[i].used = 1;
            os_keys[i].dtor = dtor;
            pthread_mutex_unlock(&os_keys_lock);
            *key = i + 1;
            return 0;
        }
    }
    pthread_mutex_unlock(&os_keys_lock);
    return 11; /* EAGAIN */
}

int pthread_key_delete(pthread_key_t key) {
    if (key == 0 || key > PTHREAD_KEYS_MAX) {
        return 22; /* EINVAL */
    }
    pthread_mutex_lock(&os_keys_lock);
    os_keys[key - 1].used = 0;
    os_keys[key - 1].dtor = 0;
    pthread_mutex_unlock(&os_keys_lock);
    return 0;
}

void *pthread_getspecific(pthread_key_t key) {
    return key == 0 || key > PTHREAD_KEYS_MAX ? 0 : os_key_values[key - 1];
}

int pthread_setspecific(pthread_key_t key, const void *value) {
    if (key == 0 || key > PTHREAD_KEYS_MAX) {
        return 22; /* EINVAL */
    }
    os_key_values[key - 1] = (void *)value;
    return 0;
}

/* Runs a thread's key destructors (POSIX: repeated while a destructor
 * left a value set, at most PTHREAD_DESTRUCTOR_ITERATIONS rounds), then its
 * thread_local destructors, newest first. */
void os_tls_run_dtors(void) {
    for (int round = 0; round < PTHREAD_DESTRUCTOR_ITERATIONS; ++round) {
        int again = 0;
        for (unsigned int i = 0; i < PTHREAD_KEYS_MAX; ++i) {
            void *v = os_key_values[i];
            void (*d)(void *) = os_keys[i].dtor;
            if (v && d) {
                os_key_values[i] = 0;
                d(v);
                again = 1;
            }
        }
        if (!again) {
            break;
        }
    }
    while (os_tls_dtors) {
        struct os_tls_dtor *d = os_tls_dtors;
        os_tls_dtors          = d->next;
        d->fn(d->obj);
        free(d);
    }
}

/* --- the scheduler ----------------------------------------------------------
 *
 *   M threads over every core the machine gives: one ready queue (FIFO), a
 *   queue of threads pinned to the boot core (UEFI's firmware calls), a
 *   table of waiters keyed by address (sys::sync's wait and wake), and a
 *   heap of deadlines. Each core has its current thread, an idle thread of
 *   its own and a timer that preempts a thread after a 10 ms quantum; a
 *   core that runs out of work halts and is woken by an interprocessor
 *   interrupt when a thread becomes ready.
 *
 *   The cores, on x86:
 *     no OS, and UEFI after ExitBootServices
 *               every core the ACPI MADT (or the MP table) lists, started
 *               by INIT-SIPI-SIPI through a trampoline page below 1 MiB
 *               that is borrowed for the bring-up and put back after;
 *     UEFI before ExitBootServices
 *               the boot core, and each core MP Services lends
 *               (StartupThisAP, event mode); the boot core keeps the
 *               firmware's interrupts, and a wrapper around each of the
 *               firmware's interrupt gates switches threads after the
 *               firmware's handler, when the interrupted code is the
 *               image's and the firmware is at TPL_APPLICATION. Firmware
 *               calls run on the boot core: a thread in the firmware gate
 *               is pinned there. ExitBootServices asks every lent core
 *               back, then starts them again by INIT-SIPI.
 *   Elsewhere one core, the boot core.
 *
 *   Locks nest in one order: a bucket's lock, then the timer heap's, then
 *   the scheduler's (SL). All three are spinlocks held with interrupts off,
 *   and SL is held across a switch and released by the context that runs
 *   next (os_finish_switch), so a thread is never resumed, on any core,
 *   before its registers are saved. Nothing that holds one allocates, and
 *   an interrupt handler never allocates, waits or frees: a dead thread's
 *   block is freed in thread context (os_reap).
 *
 *   A thread's memory is one block:
 *     [guard page][canary 64 B][stack][struct os_thr][vector area][TLS block]
 *   The canary is checked at every switch away from the thread and when it
 *   ends; a damaged one stops the program with "stack overflow". The guard
 *   page is there on x86_64 where sys owns the page tables (below); an
 *   access to it stops the program with the same report at once.
 * ------------------------------------------------------------------------- */

#if defined(__x86_64__) || defined(__i386__) || defined(__aarch64__) || defined(__riscv)                               \
    || (defined(__loongarch__) && __loongarch_grlen == 64 && defined(__UEFI__))
#define OS_SCHED 1
#endif
#if defined(OS_SCHED) && (defined(__aarch64__) || defined(__riscv))
#define OS_ARMRV 1
#endif

/* The tier: UEFI firmware (the driver defines __UEFI__ on every UEFI arch,
 * the ELF-linked ones included), x86 with no firmware (a BIOS or none), or
 * QEMU's virt board (aarch64 and riscv64 with no OS), which has no firmware.
 * OS_X86 and OS_ARMRV (aarch64, riscv64) bring up the cores beyond the boot
 * core, each its own way. */
#if defined(__UEFI__)
#define OS_UEFI 1
#elif defined(__x86_64__) || defined(__i386__)
#define OS_BARE_X86 1
#else
#define OS_VIRT 1
#endif
#if defined(__x86_64__) || defined(__i386__)
#define OS_X86 1
#if defined(OS_UEFI)
#define OS_UEFI_X86 1
#endif
#endif
#if defined(__loongarch__) && defined(OS_UEFI)
#define OS_UEFI_LA 1
#endif
/* Before ExitBootServices the boot core's thread is preempted from the
 * firmware's own timer interrupt, wrapped: os_fw_tail */
#if defined(OS_UEFI_X86) || defined(OS_UEFI_LA) || (defined(OS_ARMRV) && defined(OS_UEFI))
#define OS_UEFI_WRAP 1
#endif

#if defined(OS_CODE16)
/* 16-bit code has no mimalloc: aligned blocks of the C heap (nolibc_rt.c,
 * StaticHeap under its lock), each block's start in the word under it */
static void *os_c16_alloc(size_t n, size_t a, int zero) {
    if (a < sizeof(void *)) {
        a = sizeof(void *);
    }
    if (n > SIZE_MAX - a - sizeof(void *)) {
        return 0;
    }
    unsigned char *p = (unsigned char *)(zero ? calloc(1, n + a + sizeof(void *)) : malloc(n + a + sizeof(void *)));
    if (!p) {
        return 0;
    }
    unsigned char *q = (unsigned char *)os_round((uintptr_t)p + sizeof(void *), a);
    ((void **)q)[-1] = p;
    return q;
}
static void os_c16_free(void *q) {
    if (q) {
        free(((void **)q)[-1]);
    }
}
#define mi_malloc_aligned(n, a) os_c16_alloc(n, a, 0)
#define mi_zalloc_aligned(n, a) os_c16_alloc(n, a, 1)
#define mi_free(p)              os_c16_free(p)
#define mi_thread_done()        ((void)0)
#else
void *mi_malloc_aligned(size_t size, size_t alignment);
void *mi_zalloc_aligned(size_t size, size_t alignment);
void  mi_thread_done(void);
#endif
void  os_rt_say(const unsigned char *msg, size_t len);
int   os_crash_mine(void);
int   os_crash_active(void);
#if defined(OS_UEFI)
int        os_uefi_stall(size_t us);
extern int os_uefi_exited;
#endif
#if defined(OS_X86)
extern void (*os_x86_pf_hook)(uintptr_t addr);
int  os_x86_irq_gate(unsigned int vec, void (*fn)(void));
void *os_x86_own_idt(void);
void os_x86_own_gate(unsigned int vec, void (*fn)(void), unsigned int ist);
#endif
#if defined(OS_UEFI_X86)
/* uefi_rt.c: MP Services, events, low pages and the TPL, called on the
 * boot core with boot services up */
int       os_uefi_mp_list(uint32_t *apic_ids, uintptr_t *numbers, int max);
int       os_uefi_mp_start(uintptr_t number, void (*fn)(void *), void *arg, void **event);
int       os_uefi_event_done(void *event);
void      os_uefi_event_close(void *event);
uintptr_t os_uefi_low_page(void);
#endif
#if defined(OS_UEFI_WRAP)
int os_uefi_tpl_low(void);
#endif
#if defined(OS_UEFI_WRAP) && !defined(OS_UEFI_X86)
/* uefi_rt.c: the image's range and ACPI's root pointer, on the boot core */
int         os_uefi_image_range(uintptr_t *base, uintptr_t *size);
const void *os_uefi_acpi_rsdp(void);
#include "acpi.h"
#endif
#if defined(OS_UEFI_LA)
/* uefi_rt.c: MP Services' cores and a reserved page, on the boot core */
int       os_uefi_mp_list(uint32_t *apic_ids, uintptr_t *numbers, int max);
uintptr_t os_uefi_reserved_page(void);
#endif

enum { OS_READY, OS_RUNNING, OS_BLOCKED, OS_DEAD };
enum { OS_CORE_OFFLINE, OS_CORE_STARTING, OS_CORE_ONLINE, OS_CORE_STOPPED, OS_CORE_FIRMWARE, OS_CORE_FAILED };

#if defined(OS_UEFI)
/* the firmware gate's stack (below): what UEFI gives an application */
#define OS_FW_STACK 131072u
__attribute__((unused)) static unsigned char *os_fw_stack;
#endif

#if defined(OS_CODE16)
/* a core costs .bss in the 64 KiB the statics share with the stacks */
#ifndef KAIRO_MAX_CORES
#define KAIRO_MAX_CORES 8
#endif
#define OS_QUANTUM     1        /* ticks of the BIOS's 54.9 ms */
#define OS_TICK_MS     55
#define OS_STACK_DEF   2048u /* the memory under 64 KiB holds some 16 KiB of stacks */
#define OS_STACK_MIN   1024u
#define OS_STACK_GRAIN 16u
#define OS_IDLE_STACK  1024u
#else
#ifndef KAIRO_MAX_CORES
#define KAIRO_MAX_CORES 256
#endif
#define OS_QUANTUM     10       /* ticks of 1 ms */
#define OS_TICK_MS     1
#define OS_STACK_DEF   131072u  /* stack_size 0 */
#define OS_STACK_MIN   65536u
#define OS_STACK_GRAIN 4096u
#define OS_IDLE_STACK  32768u
#define OS_BOOT_STACK  16384u
#endif
#define OS_MAX_CORES   KAIRO_MAX_CORES
#define OS_CANARY      64u
#define OS_BUCKETS     64u

struct os_core;

struct os_thr {
    void              *sp;     /* the saved context: what os_ctx_switch pushed */
    uint64_t           id;
    uint32_t           state;
    uint32_t           done;   /* 1 once entry returned: the word join waits on */
    uint32_t           refs;   /* the handle's and the thread's own */
    uint32_t           slice;  /* ticks left of the quantum */
    struct os_thr     *next, *prev; /* the ready queue, a bucket, or the reap list */
    const uint32_t    *wait_addr;
    uint32_t           wait_seq;
    uint32_t           timed_out;
    uint32_t           heap_idx; /* in the timer heap, else ~0 */
    uint32_t           sleep_word;
    uint32_t           pin;    /* reasons it must run on the boot core (the firmware gate) */
    uint64_t           deadline;
    uint64_t           slice_t0; /* the counter when it was last given a core */
    struct os_core    *core;   /* the core it runs on; valid with interrupts off */
    void              *vec;    /* the vector area (x86) */
    unsigned char     *stack_lo, *stack_hi;
    unsigned char     *guard;  /* the not-present page under the canary, or null */
    struct os_thr     *guard_next; /* x86_64: on os_guard_wait, its guard still mapped */
    void              *tp;
    void              *block;
    void (*entry)(void *);
    void *arg;
    char  name[32];
};

#if defined(OS_SCHED)

/* --- interrupts on and off ----------------------------------------------- */

static inline uintptr_t os_irq_save(void) {
    uintptr_t f;
#if defined(__x86_64__)
    __asm__ volatile("pushfq; popq %0; cli" : "=r"(f)::"memory");
    return f & 0x200;
#elif defined(__i386__)
    __asm__ volatile("pushfl; popl %0; cli" : "=r"(f)::"memory");
    return f & 0x200;
#elif defined(__aarch64__)
    __asm__ volatile("mrs %0, daif; msr daifset, #2" : "=r"(f)::"memory");
    return f & 0x80;
#elif defined(__riscv)
    __asm__ volatile("csrrci %0, sstatus, 2" : "=r"(f)::"memory");
    return f & 2;
#elif defined(__loongarch__)
    /* CRMD.IE; a mask in $r0 or $r1 would make csrxchg a csrrd or csrwr */
    register uintptr_t m __asm__("$t0") = 4;
    f                                   = 0;
    __asm__ volatile("csrxchg %0, %1, 0x0" : "+r"(f) : "r"(m) : "memory");
    return f & 4;
#endif
}

static inline void os_irq_restore(uintptr_t f) {
    if (f) {
#if defined(__x86_64__) || defined(__i386__)
        __asm__ volatile("sti" ::: "memory");
#elif defined(__aarch64__)
        __asm__ volatile("msr daifclr, #2" ::: "memory");
#elif defined(__riscv)
        __asm__ volatile("csrsi sstatus, 2" ::: "memory");
#elif defined(__loongarch__)
        register uintptr_t m __asm__("$t0") = 4;
        uintptr_t          v                = 4;
        __asm__ volatile("csrxchg %0, %1, 0x0" : "+r"(v) : "r"(m) : "memory");
#endif
    }
}

static inline void os_pause(void) {
#if defined(__x86_64__) || defined(__i386__)
    __asm__ volatile("pause");
#elif defined(__aarch64__)
    __asm__ volatile("yield");
#else
    __asm__ volatile("nop");
#endif
}

/* Waits for an interrupt with interrupts off, then lets it be taken: the
 * wake-up an interrupt brings between the caller's check and here is not
 * lost (x86's sti takes effect after hlt has begun; wfi wakes on a pending
 * interrupt whatever the mask). */
static void os_idle_halt(void) {
#if defined(__x86_64__) || defined(__i386__)
    __asm__ volatile("sti; hlt; cli" ::: "memory");
#elif defined(__aarch64__)
    __asm__ volatile("wfi; msr daifclr, #2; isb; msr daifset, #2" ::: "memory");
#elif defined(__riscv)
    __asm__ volatile("wfi; csrsi sstatus, 2; csrci sstatus, 2" ::: "memory");
#elif defined(__loongarch__)
    /* idle ends on ESTAT.IS & ECFG.LIE whatever CRMD.IE */
    __asm__ volatile("idle 0" ::: "memory");
    os_irq_restore(1);
    (void)os_irq_save();
#endif
}

__attribute__((noreturn)) void os_halt(void); /* nolibc_rt.c */

/* --- spinlocks ----------------------------------------------------------- */

typedef struct {
    uint32_t v;
} os_spin;

/* Uncounted: only where a core may have no thread yet (os_lapic_on). The
 * scheduler's locks go through os_spin_lock below. */
static void os_spin_lock_raw(os_spin *l) {
    while (__atomic_exchange_n(&l->v, 1, __ATOMIC_ACQUIRE)) {
        while (__atomic_load_n(&l->v, __ATOMIC_RELAXED)) {
            os_pause();
        }
    }
}

static void os_spin_unlock_raw(os_spin *l) { __atomic_store_n(&l->v, 0, __ATOMIC_RELEASE); }

/* --- the counter --------------------------------------------------------- */

static uint64_t os_hz; /* counter ticks per second, 0 until measured */

static inline uint64_t os_counter(void) {
#if defined(__x86_64__) || defined(__i386__)
    return __builtin_ia32_rdtsc();
#elif defined(__aarch64__)
    uint64_t v;
    __asm__ volatile("isb; mrs %0, cntvct_el0" : "=r"(v));
    return v;
#elif defined(__riscv)
    uint64_t v;
    __asm__ volatile("rdtime %0" : "=r"(v));
    return v;
#elif defined(__loongarch__)
    uint64_t v;
    __asm__ volatile("rdtime.d %0, $zero" : "=r"(v));
    return v;
#endif
}

#if defined(OS_X86)
static inline void os_outb(uint16_t port, uint8_t v) { __asm__ volatile("outb %0, %1" ::"a"(v), "Nd"(port)); }
static inline uint8_t os_inb(uint16_t port) {
    uint8_t v;
    __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

/* the rate sources, shared with a program that has no scheduler (16-bit
 * code, --freestanding) */
#include "x86_hz.h"

static void os_cpuid(uint32_t leaf, uint32_t sub, uint32_t r[4]) {
    __asm__ volatile("cpuid" : "=a"(r[0]), "=b"(r[1]), "=c"(r[2]), "=d"(r[3]) : "a"(leaf), "c"(sub));
}
#endif

/* The counter's rate: what was found before (an earlier call, sys's clock,
 * ExitBootServices, or riscv64 UEFI's device tree at start), else what
 * the processor reports for nothing
 * (CPUID on x86, CNTFRQ on aarch64), else measured over 10 ms against the
 * first of: the firmware's Stall while UEFI's boot services
 * are up; on x86, PIT channel 2, then on a bare machine the HPET and the
 * ACPI PM timer. 0 when nothing can time it. Each source's wait is
 * bounded. */
uint64_t os_thread_measure_hz(void) {
    uint64_t hz = __atomic_load_n(&os_hz, __ATOMIC_ACQUIRE);
    if (hz) {
        return hz;
    }
#if defined(__aarch64__)
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(hz));
#elif defined(__loongarch__)
    /* the stable counter: CPUCFG word 4 (the crystal's Hz) times word 5's
     * multiplier (bits 15:0) over its divider (bits 31:16) */
    uint32_t cc, md;
    __asm__("cpucfg %0, %1" : "=r"(cc) : "r"(4));
    __asm__("cpucfg %0, %1" : "=r"(md) : "r"(5));
    if ((md & 0xFFFF) && (md >> 16)) {
        hz = (uint64_t)cc * (md & 0xFFFF) / (md >> 16);
    }
#elif defined(__x86_64__) || defined(__i386__)
    hz = os_x86_hz_cpuid();
#endif
    if (hz) {
        return hz;
    }
#if defined(OS_UEFI)
    uint64_t s0 = os_counter();
    if (os_uefi_stall(10000)) {
        return (os_counter() - s0) * 100;
    }
#endif
#if defined(__x86_64__) || defined(__i386__)
    hz = os_x86_hz_timers();
#endif
    return hz;
}

/* Called by os_uefi_exit_boot_services before the firmware goes: the last
 * moment Stall can time the counter. Free where the rate is known already
 * (the processor says it, or riscv64's device tree gave it at start);
 * Stall's 10 ms only where neither did, and on RISC-V nothing times it
 * after this. */
void os_thread_keep_hz(void) {
    if (!__atomic_load_n(&os_hz, __ATOMIC_ACQUIRE)) {
        __atomic_store_n(&os_hz, os_thread_measure_hz(), __ATOMIC_RELEASE);
    }
}

/* The rate sys::standin::clock found; the scheduler never finds its own,
 * so the two never disagree. */
void os_thread_set_counter_hz(uint64_t hz) { __atomic_store_n(&os_hz, hz, __ATOMIC_RELEASE); }

static uint64_t os_thread_clock_ms_run(void) {
    uint64_t hz = __atomic_load_n(&os_hz, __ATOMIC_ACQUIRE);
    return hz ? os_counter() / (hz / 1000 ? hz / 1000 : 1) : 0;
}


/* Counter ticks for `ns`, rounded up; ~0 when it does not fit. */
static uint64_t os_ticks_for(uint64_t ns) {
    uint64_t hz = os_hz, s = ns / 1000000000u, r = ns % 1000000000u;
    if (s && s > UINT64_MAX / hz) {
        return UINT64_MAX;
    }
    uint64_t t = s * hz, f = (r * (hz % 1000000000u) + 999999999u) / 1000000000u + r * (hz / 1000000000u);
    return t > UINT64_MAX - f ? UINT64_MAX : t + f;
}

/* --- vector state (x86) -------------------------------------------------- */

#if defined(__x86_64__) || defined(__i386__)
enum { OS_VEC_FNSAVE = 0, OS_VEC_FXSAVE = 1, OS_VEC_XSAVE = 2, OS_VEC_NONE = 3 };
/* read by the interrupt stubs */
__attribute__((used)) uint32_t  os_vec_kind;
__attribute__((used)) uint32_t  os_xcr0_lo, os_xcr0_hi;
__attribute__((used)) uintptr_t os_vec_stack; /* area bytes plus alignment slack */
static size_t                   os_vec_size;
static uint32_t                 os_mxcsr_mask = 0xFFBF;

static void os_vec_init(void) {
    uint32_t r[4];
#if !defined(__SSE__)
    /* A build without SSE (--kernel-mode) still has x87: float and double
     * on i686, long double everywhere. Its state is kept, through the same
     * detection as with SSE (each form saves x87), whenever the machine has
     * a usable FPU; clang names no macro for -mno-80387, and saving x87 a
     * program does not use costs time, never a result. */
    uintptr_t cr0;
    os_cpuid(1, 0, r);
    __asm__ volatile("mov %%cr0, %0" : "=r"(cr0));
    if (!(r[3] & 1u) || (cr0 & 4u)) { /* no CPUID.FPU, or CR0.EM set */
        os_vec_kind  = OS_VEC_NONE;
        os_vec_size  = 0;
        os_vec_stack = 0;
        return;
    }
#endif
    os_cpuid(1, 0, r);
    if ((r[2] & (1u << 26)) && (r[2] & (1u << 27))) {
        uint32_t lo, hi;
        __asm__ volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
        os_xcr0_lo = lo;
        os_xcr0_hi = hi;
        os_cpuid(0xD, 0, r);
        os_vec_kind = OS_VEC_XSAVE;
        os_vec_size = r[1];
    } else if (r[3] & (1u << 24)) {
        os_vec_kind = OS_VEC_FXSAVE;
        os_vec_size = 512;
    } else {
        os_vec_kind = OS_VEC_FNSAVE;
        os_vec_size = 108;
    }
    os_vec_stack = os_vec_size + 64;
    if (os_vec_kind != OS_VEC_FNSAVE) {
        /* MXCSR_MASK of a real image: XRSTOR and FXRSTOR fault on a
         * reserved MXCSR bit */
        static unsigned char probe[512] __attribute__((aligned(16)));
        __asm__ volatile("fxsave %0" : "=m"(probe));
        uint32_t m = *(uint32_t *)(probe + 28);
        os_mxcsr_mask = m ? m : 0xFFBF;
    }
}

static void os_vec_save(void *a) {
    if (os_vec_kind == OS_VEC_NONE) {
        return;
    }
    if (os_vec_kind == OS_VEC_XSAVE) {
#if defined(__x86_64__)
        __asm__ volatile("xsave64 (%0)" ::"r"(a), "a"(os_xcr0_lo), "d"(os_xcr0_hi) : "memory");
#else
        __asm__ volatile("xsave (%0)" ::"r"(a), "a"(os_xcr0_lo), "d"(os_xcr0_hi) : "memory");
#endif
    } else if (os_vec_kind == OS_VEC_FXSAVE) {
#if defined(__x86_64__)
        __asm__ volatile("fxsave64 (%0)" ::"r"(a) : "memory");
#else
        __asm__ volatile("fxsave (%0)" ::"r"(a) : "memory");
#endif
    } else {
        __asm__ volatile("fnsave (%0); frstor (%0)" ::"r"(a) : "memory");
    }
}

static void os_vec_restore(void *a) {
    if (os_vec_kind == OS_VEC_NONE) {
        return;
    }
    if (os_vec_kind == OS_VEC_XSAVE) {
#if defined(__x86_64__)
        __asm__ volatile("xrstor64 (%0)" ::"r"(a), "a"(os_xcr0_lo), "d"(os_xcr0_hi) : "memory");
#else
        __asm__ volatile("xrstor (%0)" ::"r"(a), "a"(os_xcr0_lo), "d"(os_xcr0_hi) : "memory");
#endif
    } else if (os_vec_kind == OS_VEC_FXSAVE) {
#if defined(__x86_64__)
        __asm__ volatile("fxrstor64 (%0)" ::"r"(a) : "memory");
#else
        __asm__ volatile("fxrstor (%0)" ::"r"(a) : "memory");
#endif
    } else {
        __asm__ volatile("frstor (%0)" ::"r"(a) : "memory");
    }
}

/* A new thread's area: every register in its initial state, the x87
 * control word and MXCSR the creator's. */
static void os_vec_new(void *a) {
    if (os_vec_kind == OS_VEC_NONE) {
        return;
    }
    memset(a, 0, os_vec_size);
    uint16_t fcw;
    __asm__ volatile("fnstcw %0" : "=m"(fcw));
    if (os_vec_kind == OS_VEC_FNSAVE) {
        *(uint32_t *)a                       = fcw;
        *(uint32_t *)((unsigned char *)a + 8) = 0xFFFF; /* every x87 register empty */
        return;
    }
    uint32_t mxcsr;
    __asm__ volatile("stmxcsr %0" : "=m"(mxcsr));
    *(uint16_t *)a                         = fcw;
    *(uint32_t *)((unsigned char *)a + 24) = mxcsr & os_mxcsr_mask;
    if (os_vec_kind == OS_VEC_XSAVE) {
        *(uint64_t *)((unsigned char *)a + 512) = 1; /* XSTATE_BV: x87 loaded from the area */
    }
}
#endif

/* --- the switch ------------------------------------------------------------
 *
 *   os_ctx_switch(save, sp) pushes the callee-saved registers of the
 *   target's convention, stores the stack pointer through `save`, loads
 *   `sp`, pops the next thread's and returns into it. A new thread's frame
 *   returns into os_thr_entry, which calls os_thread_start. aarch64 and
 *   riscv64 keep their callee-saved floating-point registers and control
 *   register in the frame too; x86 keeps all its vector state in the
 *   thread's area (os_switch). */

void os_ctx_switch(void **save, void *sp);
void os_thr_entry(void);
void os_ctx_load(void); /* os_ctx_switch's second half: the stack pointer at a saved context (x86) */

#define OS_STR2(x) #x
#define OS_STR(x)  OS_STR2(x)
#define OS_SYM(s)  OS_STR(__USER_LABEL_PREFIX__) #s

#if defined(__x86_64__) && defined(__ELF__)
#define OS_FRAME_WORDS 6 /* rbp rbx r12-r15 */
__asm__(".text\n.globl os_ctx_switch\nos_ctx_switch:\n"
        "  pushq %rbp\n  pushq %rbx\n  pushq %r12\n  pushq %r13\n  pushq %r14\n  pushq %r15\n"
        "  movq %rsp, (%rdi)\n  movq %rsi, %rsp\n"
        ".globl os_ctx_load\nos_ctx_load:\n"
        "  popq %r15\n  popq %r14\n  popq %r13\n  popq %r12\n  popq %rbx\n  popq %rbp\n  ret\n"
        ".globl os_thr_entry\nos_thr_entry:\n"
        "  andq $-16, %rsp\n  call os_thread_start\n  ud2\n");
#elif defined(__x86_64__)
#define OS_FRAME_WORDS 8 /* the Microsoft convention keeps rdi and rsi too */
__asm__(".text\n.globl os_ctx_switch\nos_ctx_switch:\n"
        "  pushq %rbp\n  pushq %rbx\n  pushq %rdi\n  pushq %rsi\n  pushq %r12\n  pushq %r13\n  pushq %r14\n  pushq %r15\n"
        "  movq %rsp, (%rcx)\n  movq %rdx, %rsp\n"
        ".globl os_ctx_load\nos_ctx_load:\n"
        "  popq %r15\n  popq %r14\n  popq %r13\n  popq %r12\n  popq %rsi\n  popq %rdi\n  popq %rbx\n  popq %rbp\n  ret\n"
        ".globl os_thr_entry\nos_thr_entry:\n"
        "  andq $-16, %rsp\n  subq $32, %rsp\n  call os_thread_start\n  ud2\n");
#elif defined(__i386__)
#define OS_FRAME_WORDS 4 /* ebp ebx esi edi */
__asm__(".text\n.globl " OS_SYM(os_ctx_switch) "\n" OS_SYM(os_ctx_switch) ":\n"
        "  pushl %ebp\n  pushl %ebx\n  pushl %esi\n  pushl %edi\n"
        "  movl 20(%esp), %eax\n  movl 24(%esp), %ecx\n  movl %esp, (%eax)\n  movl %ecx, %esp\n"
        ".globl " OS_SYM(os_ctx_load) "\n" OS_SYM(os_ctx_load) ":\n"
        "  popl %edi\n  popl %esi\n  popl %ebx\n  popl %ebp\n  retl\n"
        ".globl " OS_SYM(os_thr_entry) "\n" OS_SYM(os_thr_entry) ":\n"
        "  andl $-16, %esp\n  calll " OS_SYM(os_thread_start) "\n  ud2\n");
#elif defined(__aarch64__)
/* x19-x28, fp, lr, d8-d15, fpcr: 22 words, 176 bytes */
#define OS_FRAME_WORDS 22
__asm__(".text\n.globl os_ctx_switch\nos_ctx_switch:\n"
        "  sub sp, sp, #176\n"
        "  stp x19, x20, [sp, #0]\n  stp x21, x22, [sp, #16]\n  stp x23, x24, [sp, #32]\n"
        "  stp x25, x26, [sp, #48]\n  stp x27, x28, [sp, #64]\n  stp x29, x30, [sp, #80]\n"
        "  stp d8, d9, [sp, #96]\n  stp d10, d11, [sp, #112]\n  stp d12, d13, [sp, #128]\n  stp d14, d15, [sp, #144]\n"
        "  mrs x9, fpcr\n  str x9, [sp, #160]\n"
        "  mov x9, sp\n  str x9, [x0]\n  mov sp, x1\n"
        "  ldr x9, [sp, #160]\n  msr fpcr, x9\n"
        "  ldp d8, d9, [sp, #96]\n  ldp d10, d11, [sp, #112]\n  ldp d12, d13, [sp, #128]\n  ldp d14, d15, [sp, #144]\n"
        "  ldp x19, x20, [sp, #0]\n  ldp x21, x22, [sp, #16]\n  ldp x23, x24, [sp, #32]\n"
        "  ldp x25, x26, [sp, #48]\n  ldp x27, x28, [sp, #64]\n  ldp x29, x30, [sp, #80]\n"
        "  add sp, sp, #176\n  ret\n"
        ".globl os_thr_entry\nos_thr_entry:\n"
        "  bl os_thread_start\n  brk #1\n");
#elif defined(__riscv)
/* ra, s0-s11, fs0-fs11, fcsr: 26 words, 208 bytes; the floating-point
 * half only where the build has the D extension */
#define OS_FRAME_WORDS 26
#if defined(__riscv_flen) && __riscv_flen >= 64
#define OS_RV_FSAVE                                                                                                    \
    "  fsd fs0, 104(sp)\n  fsd fs1, 112(sp)\n  fsd fs2, 120(sp)\n  fsd fs3, 128(sp)\n  fsd fs4, 136(sp)\n  fsd fs5, 144(sp)\n" \
    "  fsd fs6, 152(sp)\n  fsd fs7, 160(sp)\n  fsd fs8, 168(sp)\n  fsd fs9, 176(sp)\n  fsd fs10, 184(sp)\n  fsd fs11, 192(sp)\n" \
    "  frcsr t0\n  sd t0, 200(sp)\n"
#define OS_RV_FLOAD                                                                                                    \
    "  ld t0, 200(sp)\n  fscsr t0\n"                                                                                    \
    "  fld fs0, 104(sp)\n  fld fs1, 112(sp)\n  fld fs2, 120(sp)\n  fld fs3, 128(sp)\n  fld fs4, 136(sp)\n  fld fs5, 144(sp)\n" \
    "  fld fs6, 152(sp)\n  fld fs7, 160(sp)\n  fld fs8, 168(sp)\n  fld fs9, 176(sp)\n  fld fs10, 184(sp)\n  fld fs11, 192(sp)\n"
#else
#define OS_RV_FSAVE ""
#define OS_RV_FLOAD ""
#endif
__asm__(".text\n.globl os_ctx_switch\nos_ctx_switch:\n"
        "  addi sp, sp, -208\n"
        "  sd ra, 0(sp)\n  sd s0, 8(sp)\n  sd s1, 16(sp)\n  sd s2, 24(sp)\n  sd s3, 32(sp)\n  sd s4, 40(sp)\n"
        "  sd s5, 48(sp)\n  sd s6, 56(sp)\n  sd s7, 64(sp)\n  sd s8, 72(sp)\n  sd s9, 80(sp)\n  sd s10, 88(sp)\n  sd s11, 96(sp)\n"
        OS_RV_FSAVE
        "  sd sp, 0(a0)\n  mv sp, a1\n"
        OS_RV_FLOAD
        "  ld ra, 0(sp)\n  ld s0, 8(sp)\n  ld s1, 16(sp)\n  ld s2, 24(sp)\n  ld s3, 32(sp)\n  ld s4, 40(sp)\n"
        "  ld s5, 48(sp)\n  ld s6, 56(sp)\n  ld s7, 64(sp)\n  ld s8, 72(sp)\n  ld s9, 80(sp)\n  ld s10, 88(sp)\n  ld s11, 96(sp)\n"
        "  addi sp, sp, 208\n  ret\n"
        ".globl os_thr_entry\nos_thr_entry:\n"
        "  call os_thread_start\n  ebreak\n");
#elif defined(__loongarch__)
/* ra, fp, s0-s8, fs0-fs7 (their low 64 bits are the psABI's callee-saved
 * part), fcsr0: 20 words, 160 bytes */
#define OS_FRAME_WORDS 20
__asm__(".text\n.globl os_ctx_switch\nos_ctx_switch:\n"
        "  addi.d $sp, $sp, -160\n"
        "  st.d $ra, $sp, 0\n  st.d $fp, $sp, 8\n  st.d $s0, $sp, 16\n  st.d $s1, $sp, 24\n  st.d $s2, $sp, 32\n"
        "  st.d $s3, $sp, 40\n  st.d $s4, $sp, 48\n  st.d $s5, $sp, 56\n  st.d $s6, $sp, 64\n  st.d $s7, $sp, 72\n"
        "  st.d $s8, $sp, 80\n"
        "  fst.d $fs0, $sp, 88\n  fst.d $fs1, $sp, 96\n  fst.d $fs2, $sp, 104\n  fst.d $fs3, $sp, 112\n"
        "  fst.d $fs4, $sp, 120\n  fst.d $fs5, $sp, 128\n  fst.d $fs6, $sp, 136\n  fst.d $fs7, $sp, 144\n"
        "  movfcsr2gr $t0, $fcsr0\n  st.d $t0, $sp, 152\n"
        "  st.d $sp, $a0, 0\n  move $sp, $a1\n"
        "  ld.d $t0, $sp, 152\n  movgr2fcsr $fcsr0, $t0\n"
        "  fld.d $fs0, $sp, 88\n  fld.d $fs1, $sp, 96\n  fld.d $fs2, $sp, 104\n  fld.d $fs3, $sp, 112\n"
        "  fld.d $fs4, $sp, 120\n  fld.d $fs5, $sp, 128\n  fld.d $fs6, $sp, 136\n  fld.d $fs7, $sp, 144\n"
        "  ld.d $ra, $sp, 0\n  ld.d $fp, $sp, 8\n  ld.d $s0, $sp, 16\n  ld.d $s1, $sp, 24\n  ld.d $s2, $sp, 32\n"
        "  ld.d $s3, $sp, 40\n  ld.d $s4, $sp, 48\n  ld.d $s5, $sp, 56\n  ld.d $s6, $sp, 64\n  ld.d $s7, $sp, 72\n"
        "  ld.d $s8, $sp, 80\n"
        "  addi.d $sp, $sp, 160\n  jr $ra\n"
        ".globl os_thr_entry\nos_thr_entry:\n"
        "  bl os_thread_start\n  break 1\n");
#endif

/* A new context's first frame at the top of a stack (`top` 16-aligned):
 * os_ctx_switch pops it and returns into `entry`, with the stack as after
 * a call. A thread's is os_thr_entry; any other `entry` is a plain
 * function that never returns. */
static void *os_frame_new(unsigned char *top, void (*entry)(void)) {
#if defined(__x86_64__) || defined(__i386__)
    uintptr_t *f = (uintptr_t *)top - OS_FRAME_WORDS - 1;
    /* x86_64: 16-aligned at the frame's start, so os_thr_entry starts as a
     * function does, 8 off; i686 aligns for itself */
    if (((uintptr_t)f & 15) != 0) {
        f = (uintptr_t *)((uintptr_t)f & ~(uintptr_t)15);
    }
    memset(f, 0, OS_FRAME_WORDS * sizeof(uintptr_t));
    f[OS_FRAME_WORDS] = (uintptr_t)entry;
    return f;
#elif defined(__aarch64__)
    uint64_t *f = (uint64_t *)top - OS_FRAME_WORDS;
    memset(f, 0, OS_FRAME_WORDS * 8);
    f[11] = (uint64_t)(uintptr_t)entry; /* lr */
    uint64_t fpcr;
    __asm__ volatile("mrs %0, fpcr" : "=r"(fpcr));
    f[20] = fpcr; /* the creator's rounding and traps */
    return f;
#elif defined(__riscv)
    uint64_t *f = (uint64_t *)top - OS_FRAME_WORDS;
    memset(f, 0, OS_FRAME_WORDS * 8);
    f[0] = (uint64_t)(uintptr_t)entry; /* ra */
#if defined(__riscv_flen) && __riscv_flen >= 64
    uint64_t fcsr;
    __asm__ volatile("frcsr %0" : "=r"(fcsr));
    f[25] = fcsr & 0xE0; /* the creator's rounding mode, no flags raised */
#endif
    return f;
#elif defined(__loongarch__)
    uint64_t *f = (uint64_t *)top - OS_FRAME_WORDS;
    memset(f, 0, OS_FRAME_WORDS * 8);
    f[0] = (uint64_t)(uintptr_t)entry; /* ra */
    uint64_t fcsr;
    __asm__ volatile("movfcsr2gr %0, $fcsr0" : "=r"(fcsr));
    f[19] = fcsr & 0x31F; /* the creator's enables and rounding mode, no flags raised */
    return f;
#endif
}

/* --- the cores and the threads' shared state ------------------------------ */

#if defined(OS_X86)
/* What a core lent by MP Services had before the scheduler took it, put
 * back as found when it returns to the firmware. */
struct os_fw_state {
    uint16_t  gdt_limit, idt_limit, tr;
    uintptr_t gdt_base, idt_base;
    uintptr_t cr0, cr4;
    uint64_t  xcr0, tls_base;
    uint32_t  svr, lvt, div, tpr, init;
};
#endif

#if defined(OS_ARMRV)
/* What os_core_entry reads, at fixed offsets: the stack, the thread
 * register, the record, the boot core's translation registers (TTBR0, TCR,
 * MAIR, SCTLR on aarch64; satp on riscv64, in ttbr) and riscv64's gp. */
struct os_boot {
    uint64_t sp, tp, core, ttbr, tcr, mair, sctlr, gp;
};
#endif

struct os_core {
    struct os_thr *current;
    struct os_thr *idle;
    os_spin       *unlock[2]; /* released by the context that runs next */
    struct os_thr *dead;      /* the thread that switched away for the last time */
    uint64_t       hwid;      /* APIC id, MPIDR's affinity, hart id */
    uint32_t       index;
    uint32_t       state;     /* OS_CORE_* */
    uint32_t       recall;    /* UEFI: asked back to the firmware */
    uint32_t       ticks;     /* its timer runs, so a halt ends */
    uint32_t       in_tail;   /* inside the firmware interrupt wrapper's TPL test */
    volatile uint32_t spins;  /* spinlocks it holds or is taking (os_spin_lock) */
    void          *fw_sp;     /* UEFI: the lent core's firmware context */
    unsigned char *boot_top;  /* the stack it starts on (x86: the trampoline's) */
#if defined(OS_ARMRV)
    struct os_boot boot;
    uint32_t       gic_if;    /* aarch64: its GICv2 CPU interface's bit */
#endif
#if defined(OS_X86)
    unsigned char *gdt;       /* its copy of the boot core's GDT */
    uint16_t       gdt_limit, tss_sel;
    void          *fw_vec;    /* the firmware context's vector state */
    void          *event;     /* UEFI: StartupThisAP's */
    uintptr_t      mp_number; /* UEFI: its processor number */
    struct os_thr *handoff;   /* UEFI: a crash's owner, for the boot core to run on */
    struct os_fw_state fw;
#endif
#if defined(OS_UEFI_LA)
    /* what a core the scheduler started had in the firmware's start code */
    uint64_t       la_crmd, la_euen, la_eentry, la_ecfg;
    uint32_t       la_ipi_en;
#endif
} __attribute__((aligned(64)));

static struct os_core os_cores[OS_MAX_CORES];
static uint32_t       os_ncores = 1; /* entries of os_cores in use; [0] is the boot core */
#define OS_BSP (&os_cores[0])

static os_spin        os_sl;
static struct os_thr *os_rq_head, *os_rq_tail; /* ready */
static struct os_thr *os_pq_head, *os_pq_tail; /* ready and pinned to the boot core */
static uint64_t       os_idle_mask[(OS_MAX_CORES + 63) / 64]; /* cores halted for want of work, under SL */
static struct os_thr *os_reap_list;                           /* under SL */
static int            os_started;
static uint64_t       os_next_id = 2; /* the main thread is 1 */
static uint32_t       os_live;        /* threads with a block, for the heap's capacity */
/* refs 1, its own, never dropped: a timed wait's expiry takes and drops a
 * reference (os_timeouts), and a drop to 0 would reap this static record
 * while it runs */
static struct os_thr  os_main_thr = {.id = 1, .state = OS_RUNNING, .refs = 1, .heap_idx = ~0u, .core = &os_cores[0], .name = "main"};
static int            os_frozen;      /* UEFI: the boot core keeps its thread (ExitBootServices) */
static uint32_t       os_stopping;    /* a crash or the program's end: the other cores stop */
static struct os_thr *os_stop_keep;   /* the thread that stops them, never stopped */
static struct os_core *os_stop_spare; /* its core then, which runs on */
static struct os_thr *os_crash_thr;   /* the thread that owns a crash */
static struct os_thr *os_crash_moving; /* UEFI: a crash's owner a lent core handed to the boot core */
static uint32_t       os_crash_ipi;    /* UEFI: the boot core took the stop vector that announced it */

static struct {
    os_spin        lock;
    struct os_thr *head, *tail;
} os_buckets[OS_BUCKETS];

static os_spin         os_tl;
static struct os_thr **os_heap;
static uint32_t        os_heap_n, os_heap_cap;
static uint64_t        os_heap_min = UINT64_MAX; /* the earliest deadline, read without TL */

static inline struct os_thr *os_self(void) { return (struct os_thr *)os_self_raw(); }

/* The calling core: its current thread's, which every core always has (an
 * idle thread at least). Interrupts off, or the answer may be stale. */
static inline struct os_core *os_this_core(void) { return os_self()->core; }

/* SL, and the core that holds it (a crash on that core cannot park). A
 * context switch hands SL to the next context on the same core, which
 * releases it in os_finish_switch. */
static struct os_core *os_sl_core;

/* The scheduler's spinlocks, counted on the core while one is held or
 * being taken: a stop's NMI must not drop a core inside one (os_nmi_leave),
 * or the owner of a crash spins on it for good. Not counted while it spins,
 * holding nothing. Interrupts off, so lock and unlock run on one core; the
 * signal fences keep the count's order against an NMI on that core. */
static void os_spin_lock(os_spin *l) {
    struct os_core *c = os_this_core();
    for (;;) {
        ++c->spins;
        __atomic_signal_fence(__ATOMIC_SEQ_CST);
        if (!__atomic_exchange_n(&l->v, 1, __ATOMIC_ACQUIRE)) {
            return;
        }
        __atomic_signal_fence(__ATOMIC_SEQ_CST);
        --c->spins;
        while (__atomic_load_n(&l->v, __ATOMIC_RELAXED)) {
            os_pause();
        }
    }
}

static void os_spin_unlock(os_spin *l) {
    struct os_core *c = os_this_core();
    __atomic_store_n(&l->v, 0, __ATOMIC_RELEASE);
    __atomic_signal_fence(__ATOMIC_SEQ_CST);
    --c->spins;
}

static void os_sl_lock(void) {
    os_spin_lock(&os_sl);
    os_sl_core = os_this_core();
}

static void os_sl_unlock(void) {
    os_sl_core = 0;
    os_spin_unlock(&os_sl);
}

static void os_q_push(struct os_thr **head, struct os_thr **tail, struct os_thr *t) {
    t->state = OS_READY;
    t->next  = 0;
    if (*tail) {
        (*tail)->next = t;
    } else {
        *head = t;
    }
    *tail = t;
}

static struct os_thr *os_q_pop(struct os_thr **head, struct os_thr **tail) {
    struct os_thr *t = *head;
    if (t) {
        *head = t->next;
        if (!*head) {
            *tail = 0;
        }
        t->next = 0;
    }
    return t;
}

/* A thread that has to run on the boot core is in its own queue. */
static int os_pinned_away(struct os_thr *t, struct os_core *c) { return t->pin && c != OS_BSP; }

/* Whether core `c` has to stop now: a crash or the program's end stops
 * every core but the one that asked, and the boot core while UEFI's boot
 * services are up (it reports the crash and gives the image back). */
static int os_stop_here(struct os_core *c) {
    if (!__atomic_load_n(&os_stopping, __ATOMIC_ACQUIRE) || c->current == os_stop_keep) {
        return 0;
    }
#if defined(OS_UEFI)
    if (c == OS_BSP && !os_uefi_exited) {
        return 0;
    }
    if (c->fw_sp && !os_uefi_exited) {
        return 1; /* a lent core goes back to the firmware */
    }
#endif
    return c != os_stop_spare;
}

/* Takes `t` out of a ready queue, under SL; 0 when it is in neither. */
static struct os_thr *os_q_take(struct os_thr *t) {
    struct os_thr **heads[2] = {&os_rq_head, &os_pq_head}, **tails[2] = {&os_rq_tail, &os_pq_tail};
    for (int q = 0; q < 2; ++q) {
        for (struct os_thr *p = 0, *i = *heads[q]; i; p = i, i = i->next) {
            if (i == t) {
                if (p) {
                    p->next = i->next;
                } else {
                    *heads[q] = i->next;
                }
                if (*tails[q] == i) {
                    *tails[q] = p;
                }
                i->next = 0;
                return i;
            }
        }
    }
    return 0;
}

/* The next thread for core `c`, under SL; 0 when it should idle. Once the
 * cores are being stopped only the thread that stops them runs, so one
 * crash report is written, where its core still may. */
static struct os_thr *os_pick(struct os_core *c) {
    if (c->recall || os_stop_here(c)) {
        return 0;
    }
    if (__atomic_load_n(&os_stopping, __ATOMIC_ACQUIRE)) {
        return os_pinned_away(os_stop_keep, c) ? 0 : os_q_take(os_stop_keep);
    }
    struct os_thr *t = 0;
    if (c == OS_BSP) {
        t = os_q_pop(&os_pq_head, &os_pq_tail);
    }
    return t ? t : os_q_pop(&os_rq_head, &os_rq_tail);
}

static int os_work_for(struct os_core *c) {
    return __atomic_load_n(&os_rq_head, __ATOMIC_RELAXED) || (c == OS_BSP && __atomic_load_n(&os_pq_head, __ATOMIC_RELAXED));
}

/* A halted core to wake, its bit cleared. A core that left ONLINE (asked
 * back by the firmware, stopped) or is being asked back loses its bit here
 * without being picked: a wake-up sent there would run nothing. */
static struct os_core *os_idle_take(void) {
    for (uint32_t w = 0; w < (os_ncores + 63) / 64; ++w) {
        while (os_idle_mask[w]) {
            uint32_t b = (uint32_t)__builtin_ctzll(os_idle_mask[w]);
            os_idle_mask[w] &= ~(1ull << b);
            struct os_core *c = &os_cores[w * 64 + b];
            if (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE && !c->recall) {
                return c;
            }
        }
    }
    return 0;
}

static void os_send_resched(struct os_core *c);

/* Puts `t` on the queue it belongs in, under SL, and picks a halted core
 * to run it: returned, to be woken once SL is released. A pinned thread
 * wakes the boot core whatever it is doing, so a busy boot core switches
 * at its next safe point. */
static struct os_core *os_ready_locked(struct os_thr *t) {
    if (t->pin) {
        os_q_push(&os_pq_head, &os_pq_tail, t);
        os_idle_mask[0] &= ~1ull;
        return OS_BSP;
    }
    os_q_push(&os_rq_head, &os_rq_tail, t);
    return os_idle_take();
}

#if defined(OS_CODE16)
/* --- 16-bit code: memory under 64 KiB for stacks ---------------------------
 *
 *   From the end of .bss to 8 KiB under the stack top the image's start
 *   code set, which the link keeps for the main thread, and from the end
 *   of the image to 64 KiB when it ends below (the heap starts at 64 KiB,
 *   legacy_start.cc): real-mode stacks must lie in the first 64 KiB. First fit
 *   over a list of free ranges, address ordered and joined on free, sizes
 *   in 16-byte units; the list's nodes live in the free ranges. Taken on
 *   the first use, under a spinlock with interrupts off. */
#define OS_MAIN_STACK 0x2000u
extern char __bss_end[] __attribute__((weak));
extern char __kairo_stack_top[] __attribute__((weak));
extern char _end[] __attribute__((weak));

struct os_low_range {
    size_t               size;
    struct os_low_range *next;
};
static struct os_low_range *os_low_list;
static int                  os_low_ready;
static os_spin              os_low_lock;

/* [p, p + n) back on the list, joined with its neighbours; n a multiple of
 * 16. With os_low_lock held. */
static void os_low_put(unsigned char *p, size_t n) {
    struct os_low_range **pp = &os_low_list, *prev = 0;
    while (*pp && (uintptr_t)*pp < (uintptr_t)p) {
        prev = *pp;
        pp   = &(*pp)->next;
    }
    struct os_low_range *r = (struct os_low_range *)p;
    r->size                = n;
    r->next                = *pp;
    *pp                    = r;
    if (r->next && (uintptr_t)r + r->size == (uintptr_t)r->next) {
        r->size += r->next->size;
        r->next = r->next->next;
    }
    if (prev && (uintptr_t)prev + prev->size == (uintptr_t)r) {
        prev->size += r->size;
        prev->next = r->next;
    }
}

/* `n` bytes (a multiple of 16) aligned to `align` (a power of two, at
 * least 16), or null. */
static unsigned char *os_low_alloc(size_t n, size_t align) {
    n           = os_round(n, 16);
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_low_lock);
    if (!os_low_ready) {
        os_low_ready = 1;
        uintptr_t lo = os_round((uintptr_t)__bss_end, 16), hi = ((uintptr_t)__kairo_stack_top - OS_MAIN_STACK) & ~(uintptr_t)15;
        if (__bss_end && (uintptr_t)__kairo_stack_top <= 0x10000 && hi >= lo + 64) {
            os_low_put((unsigned char *)lo, hi - lo);
        }
        uintptr_t end = os_round((uintptr_t)_end, 16);
        if (_end && end + 64 <= 0x10000) {
            os_low_put((unsigned char *)end, 0x10000 - end);
        }
    }
    unsigned char *got = 0;
    for (struct os_low_range **pp = &os_low_list; *pp; pp = &(*pp)->next) {
        uintptr_t r = (uintptr_t)*pp, end = r + (*pp)->size, at = os_round(r, align);
        if (at + n > end) {
            continue;
        }
        struct os_low_range *next = (*pp)->next;
        /* the slack before `at` stays a range, as does the rest after it */
        if (at + n + sizeof(struct os_low_range) <= end) {
            struct os_low_range *rest = (struct os_low_range *)(at + n);
            rest->size                = end - (at + n);
            rest->next                = next;
            next                      = rest;
        }
        if (at - r >= sizeof(struct os_low_range)) {
            (*pp)->size = at - r;
            (*pp)->next = next;
        } else {
            *pp = next;
        }
        got = (unsigned char *)at;
        break;
    }
    os_spin_unlock(&os_low_lock);
    os_irq_restore(f);
    return got;
}

static void os_low_free(unsigned char *p, size_t n) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_low_lock);
    os_low_put(p, os_round(n, 16));
    os_spin_unlock(&os_low_lock);
    os_irq_restore(f);
}
#endif

/* --- canaries ------------------------------------------------------------ */

static uintptr_t os_canary_word(unsigned char *lo, unsigned int i) {
    return (uintptr_t)0x9E3779B97F4A7C15ull ^ (uintptr_t)(lo + i * OS_W);
}

static void os_canary_set(unsigned char *lo) {
    for (unsigned int i = 0; i < OS_CANARY / OS_W; ++i) {
        ((uintptr_t *)lo)[i] = os_canary_word(lo, i);
    }
}

/* The stack an overflow's report runs on when the thread's own is the
 * damage: the canary is found at a switch, and the thread may be far below
 * it. One crash owner at a time, so one stack. The size is x86_rt.c's fault
 * stack; a 16-bit image keeps it under 64 KiB, out of the room the threads'
 * stacks share (2 KiB leaves 11 of the 13 1 KiB stacks a test image holds). */
#if defined(OS_CODE16)
#define OS_CRASH_STACK 2048u
#else
#define OS_CRASH_STACK 16384u
#endif
static unsigned char os_crash_stack[OS_CRASH_STACK] __attribute__((aligned(16)));
static char          os_overflow_msg[64]; /* written by the crash owner alone */
static size_t        os_overflow_len;

__attribute__((noreturn, cold)) static void os_overflow_fault(void) {
    os_fault((const unsigned char *)os_overflow_msg, os_overflow_len, KAIRO_RT_SIG_SEGV);
}

/* A thread's stack overflowed: a crash like the CPU fault it would be on a
 * hosted OS (a SIGSEGV), so the program's @signal_handler or @crash_handler
 * gets it, and without either the message is written and the program
 * stops. `on_fault_stack`: the guard page's fault, already on the core's
 * fault stack; else the thread's own stack is what broke and the report
 * moves to os_crash_stack. */
__attribute__((noreturn, cold)) static void os_overflow(struct os_thr *t, int on_fault_stack) {
    kairo_rt_crash_enter(); /* only the owner of the crash goes on */
    static const char head[] = "kairo: stack overflow on thread ";
    memcpy(os_overflow_msg, head, sizeof head - 1);
    size_t   n = sizeof head - 1;
    char     digits[24];
    int      d = 0;
    uint64_t v = t->id;
    do {
        digits[d++] = (char)('0' + v % 10);
        v /= 10;
    } while (v);
    while (d) {
        os_overflow_msg[n++] = digits[--d];
    }
    os_overflow_len = n;
    if (!on_fault_stack) {
        void *dropped;
        /* 64 bytes of slack above the frame: the Microsoft x86_64 convention's shadow space */
        os_ctx_switch(&dropped, os_frame_new(os_crash_stack + OS_CRASH_STACK - 64, os_overflow_fault));
    }
    os_overflow_fault();
}

/* Not while any crash is under way: a thread that lost the crash parks
 * through the scheduler with the canary it may have damaged itself. */
static void os_canary_check(struct os_thr *t) {
    if (!t->stack_lo || os_crash_active()) {
        return; /* the main thread runs on the boot stack */
    }
    for (unsigned int i = 0; i < OS_CANARY / OS_W; ++i) {
        if (((uintptr_t *)t->stack_lo)[i] != os_canary_word(t->stack_lo, i)) {
            os_overflow(t, 0);
        }
    }
}

/* --- switching ----------------------------------------------------------- */

static void os_core_stop(struct os_core *c);
#if defined(OS_UEFI_X86)
static int  os_crash_due(struct os_core *c);
static void os_crash_take(struct os_core *c);
#endif

/* The end of a switch, first thing in every resumed context: the core is
 * the one the context runs on now, which need not be the one it left. */
static void os_finish_switch(void) {
    struct os_core *c = os_this_core();
    if (c->dead) {
        c->dead->next = os_reap_list;
        os_reap_list  = c->dead;
        c->dead       = 0;
    }
    os_spin *a = c->unlock[0], *b = c->unlock[1];
    c->unlock[0] = c->unlock[1] = 0;
    if (a == &os_sl || b == &os_sl) {
        os_sl_core = 0;
    }
    if (b) {
        os_spin_unlock(b);
    }
    if (a) {
        os_spin_unlock(a);
    }
}

/* With interrupts off and SL held (released by the next context). The
 * canary of `from` was checked before SL was taken. */
static void os_switch(struct os_core *c, struct os_thr *from, struct os_thr *to) {
#if defined(OS_X86)
    os_vec_save(from->vec);
#endif
    c->current   = to;
    to->core     = c;
    to->state    = OS_RUNNING;
    to->slice    = OS_QUANTUM;
    to->slice_t0 = os_counter();
    os_tls_set(to->tp);
#if defined(__x86_64__)
    /* this core may still cache the large mapping the guard page was split
     * out of; dropping it here, before the thread runs, makes the guard
     * exact on every core with no shootdown */
    if (to->guard) {
        __asm__ volatile("invlpg (%0)" ::"r"(to->guard) : "memory");
    }
#endif
    os_ctx_switch(&from->sp, to->sp);
    /* resumed, maybe on another core: `from` is this thread again */
#if defined(OS_X86)
    os_vec_restore(from->vec);
#endif
    os_finish_switch();
}

/* Runs the next ready thread in place of the current one, with interrupts
 * off. `requeue`: the current thread goes to the tail of its queue; else
 * it has already been parked (a wait) or ended. `extra` is a lock the next
 * context releases after SL. */
static void os_timeouts(void);

static void os_schedule(int requeue, os_spin *extra) {
    struct os_core *c = os_this_core();
    if (os_stop_here(c)) {
        if (extra) {
            os_spin_unlock(extra);
        }
        os_core_stop(c);
    }
#if defined(OS_UEFI_X86)
    /* os_crash_due's TPL probe turns interrupts on with extra still held: ok
     * only because no boot-core handler takes a scheduler lock before EBS
     * (os_fw_tail returns on in_tail, os_irq's 0x41/0x42 path takes none) */
    if (c == OS_BSP && os_crash_due(c)) {
        if (extra) {
            os_spin_unlock(extra);
        }
        os_crash_take(c);
    }
#endif
    /* the canary of a thread that runs on, before SL: the overflow's report
     * must take no lock this core holds. A wait checks it before its bucket
     * lock (os_thread_wait), an end before the last switch. */
    if (!extra && c->current->state == OS_RUNNING) {
        os_canary_check(c->current);
    }
#if defined(OS_UEFI) || defined(OS_VIRT)
    /* No tick of the scheduler's may end the waits here (the UEFI boot core
     * before ExitBootServices, aarch64 and riscv64 UEFI, the virt board),
     * and a thread that only yields never lets idle run: every switch does.
     * Not from a wait, whose bucket lock (`extra`) the timeout path would
     * take again. */
    if (!extra) {
        os_timeouts();
    }
#endif
    os_sl_lock();
    struct os_thr *cur = c->current;
    int stay = cur->state == OS_RUNNING && !c->recall && !os_pinned_away(cur, c)
            && !(__atomic_load_n(&os_stopping, __ATOMIC_ACQUIRE) && cur != os_stop_keep);
    if (stay && c == OS_BSP && os_frozen) {
        os_sl_unlock();
        if (extra) {
            os_spin_unlock(extra);
        }
        return;
    }
    struct os_thr *next = os_pick(c);
    if (!next) {
        if (stay) {
            cur->slice    = OS_QUANTUM;
            cur->slice_t0 = os_counter();
            os_sl_unlock();
            if (extra) {
                os_spin_unlock(extra);
            }
            return;
        }
        next = c->idle;
    }
    if (next == cur) {
        os_sl_unlock();
        if (extra) {
            os_spin_unlock(extra);
        }
        return;
    }
    struct os_core *wake = 0;
    if (requeue && cur != c->idle && cur->state == OS_RUNNING) {
        wake = os_ready_locked(cur);
    }
    if (wake && wake != c) {
        os_send_resched(wake);
    }
    c->unlock[0] = &os_sl;
    c->unlock[1] = extra;
    os_switch(c, cur, next);
}

static void os_make_ready(struct os_thr *t) {
    uintptr_t f = os_irq_save();
    os_sl_lock();
    struct os_core *wake = os_ready_locked(t);
    os_sl_unlock();
    if (wake && wake != os_this_core()) {
        os_send_resched(wake);
    }
    os_irq_restore(f);
}

/* --- the timer heap ------------------------------------------------------ */

static int os_heap_less(uint32_t a, uint32_t b) { return os_heap[a]->deadline < os_heap[b]->deadline; }

static void os_heap_swap(uint32_t a, uint32_t b) {
    struct os_thr *t = os_heap[a];
    os_heap[a]       = os_heap[b];
    os_heap[b]       = t;
    os_heap[a]->heap_idx = a;
    os_heap[b]->heap_idx = b;
}

static void os_heap_fix(uint32_t i) {
    while (i && os_heap_less(i, (i - 1) / 2)) {
        os_heap_swap(i, (i - 1) / 2);
        i = (i - 1) / 2;
    }
    for (;;) {
        uint32_t l = 2 * i + 1, r = l + 1, m = i;
        if (l < os_heap_n && os_heap_less(l, m)) {
            m = l;
        }
        if (r < os_heap_n && os_heap_less(r, m)) {
            m = r;
        }
        if (m == i) {
            break;
        }
        os_heap_swap(i, m);
        i = m;
    }
    __atomic_store_n(&os_heap_min, os_heap_n ? os_heap[0]->deadline : UINT64_MAX, __ATOMIC_RELAXED);
}

/* Under TL; the capacity was grown in create, so this never allocates. */
static void os_heap_insert(struct os_thr *t) {
    t->heap_idx        = os_heap_n;
    os_heap[os_heap_n++] = t;
    os_heap_fix(t->heap_idx);
}

static void os_heap_remove(struct os_thr *t) {
    uint32_t i = t->heap_idx;
    if (i == ~0u) {
        return;
    }
    t->heap_idx = ~0u;
    if (i != --os_heap_n) {
        os_heap[i]           = os_heap[os_heap_n];
        os_heap[i]->heap_idx = i;
        os_heap_fix(i);
    } else {
        __atomic_store_n(&os_heap_min, os_heap_n ? os_heap[0]->deadline : UINT64_MAX, __ATOMIC_RELAXED);
    }
}

/* Room for one entry per live thread, allocated before any lock is taken. */
static int os_heap_reserve(uint32_t want) {
    if (want <= __atomic_load_n(&os_heap_cap, __ATOMIC_RELAXED)) {
        return 1;
    }
    uint32_t        cap = want < 8 ? 8 : want * 2;
    struct os_thr **n   = (struct os_thr **)malloc(cap * sizeof *n);
    if (!n) {
        return 0;
    }
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_tl);
    struct os_thr **old = 0;
    if (cap > os_heap_cap) {
        if (os_heap_n) {
            memcpy(n, os_heap, os_heap_n * sizeof *n);
        }
        old         = os_heap;
        os_heap     = n;
        os_heap_cap = cap;
        n           = 0;
    }
    os_spin_unlock(&os_tl);
    os_irq_restore(f);
    free(n ? (void *)n : (void *)old);
    return 1;
}

/* --- references and reaping ---------------------------------------------- */

static void os_thr_free(struct os_thr *t);

/* Threads whose entry returned that are not reaped yet: their memory comes
 * back once each has switched away for the last time (os_reap). */
static uint32_t os_dying;
void            os_thread_yield(void);

static void os_unref(struct os_thr *t) {
    if (__atomic_sub_fetch(&t->refs, 1, __ATOMIC_ACQ_REL) == 0) {
        __atomic_sub_fetch(&os_live, 1, __ATOMIC_RELAXED);
        os_thr_free(t);
    }
}

/* Drops the thread's own reference of every thread that has switched away
 * for the last time. Thread context only: it frees. */
static void os_reap(void) {
    uintptr_t f = os_irq_save();
    os_sl_lock();
    struct os_thr *l = os_reap_list;
    os_reap_list     = 0;
    os_sl_unlock();
    os_irq_restore(f);
    while (l) {
        struct os_thr *n = l->next;
        os_unref(l);
        __atomic_sub_fetch(&os_dying, 1, __ATOMIC_RELEASE);
        l = n;
    }
}

/* --- waiting and waking -------------------------------------------------- */

static uint32_t os_bucket_of(const uint32_t *addr) {
#if UINTPTR_MAX > 0xFFFFFFFFu
    return (uint32_t)((((uintptr_t)addr >> 2) * 0x9E3779B97F4A7C15ull) >> (64 - 6));
#else
    return (uint32_t)((((uintptr_t)addr >> 2) * 0x9E3779B9u) >> (32 - 6));
#endif
}

static void os_bucket_remove(uint32_t b, struct os_thr *t) {
    if (t->prev) {
        t->prev->next = t->next;
    } else {
        os_buckets[b].head = t->next;
    }
    if (t->next) {
        t->next->prev = t->prev;
    } else {
        os_buckets[b].tail = t->prev;
    }
    t->next = t->prev = 0;
}

static int os_thread_wait_run(const uint32_t *addr, uint32_t expected, uint64_t timeout_ns, int has_timeout) {
    struct os_thr *cur = os_self();
    uint64_t       dl  = UINT64_MAX;
    if (has_timeout) {
        uint64_t t = os_ticks_for(timeout_ns), now = os_counter();
        dl         = t > UINT64_MAX - now ? UINT64_MAX : now + t;
    }
    uint32_t  b = os_bucket_of(addr);
    uintptr_t f = os_irq_save();
    os_canary_check(cur); /* before the bucket lock, which the report must not need */
    os_spin_lock(&os_buckets[b].lock);
    if (__atomic_load_n(addr, __ATOMIC_ACQUIRE) != expected) {
        os_spin_unlock(&os_buckets[b].lock);
        os_irq_restore(f);
        return 1;
    }
    cur->wait_addr = addr;
    cur->wait_seq += 1;
    cur->timed_out = 0;
    cur->state     = OS_BLOCKED;
    cur->next      = 0;
    cur->prev      = os_buckets[b].tail;
    if (os_buckets[b].tail) {
        os_buckets[b].tail->next = cur;
    } else {
        os_buckets[b].head = cur;
    }
    os_buckets[b].tail = cur;
    if (dl != UINT64_MAX) {
        os_spin_lock(&os_tl);
        cur->deadline = dl;
        os_heap_insert(cur);
        os_spin_unlock(&os_tl);
    }
    os_schedule(0, &os_buckets[b].lock);
    os_irq_restore(f);
    return !cur->timed_out;
}

static void os_thread_wake_run(const uint32_t *addr, int all) {
    uint32_t       b    = os_bucket_of(addr);
    struct os_thr *woke = 0, **tail = &woke;
    uintptr_t      f    = os_irq_save();
    os_spin_lock(&os_buckets[b].lock);
    for (struct os_thr *t = os_buckets[b].head; t;) {
        struct os_thr *n = t->next;
        if (t->wait_addr == addr) {
            os_bucket_remove(b, t);
            if (t->heap_idx != ~0u) {
                os_spin_lock(&os_tl);
                os_heap_remove(t);
                os_spin_unlock(&os_tl);
            }
            *tail = t;
            tail  = &t->next;
            if (!all) {
                break;
            }
        }
        t = n;
    }
    os_spin_unlock(&os_buckets[b].lock);
    while (woke) {
        struct os_thr *n = woke->next;
        os_make_ready(woke);
        woke = n;
    }
    os_irq_restore(f);
}

/* The entries sys and the mutexes call. Before the scheduler starts there
 * is one thread: nothing else can change the word (the caller reads it
 * again) and no one waits. Through OS_COLD, so a 16-bit program with no
 * thread links neither half. */
int os_thread_wait(const uint32_t *addr, uint32_t expected, uint64_t timeout_ns, int has_timeout) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return 1;
    }
    return OS_COLD(os_thread_wait_run)(addr, expected, timeout_ns, has_timeout);
}

void os_thread_wake(const uint32_t *addr, int all) {
    if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        OS_COLD(os_thread_wake_run)(addr, all);
    }
}

/* 16-bit code before its first thread has no clock (0: one try, for the
 * crash's heap lock). */
uint64_t os_thread_clock_ms(void) {
#if defined(OS_CODE16)
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return 0;
    }
#endif
    return OS_COLD(os_thread_clock_ms_run)();
}

/* Ends every wait whose deadline has passed. Interrupts off. A popped
 * thread is held by a reference until its bucket says whether a wake came
 * first, so it cannot be freed in between on another core. */
static void os_timeouts(void) {
    uint64_t now = os_counter();
    while (__atomic_load_n(&os_heap_min, __ATOMIC_RELAXED) <= now) {
        os_spin_lock(&os_tl);
        if (!os_heap_n || os_heap[0]->deadline > now) {
            os_spin_unlock(&os_tl);
            break;
        }
        struct os_thr  *t    = os_heap[0];
        uint32_t        seq  = t->wait_seq;
        const uint32_t *addr = t->wait_addr;
        __atomic_add_fetch(&t->refs, 1, __ATOMIC_ACQ_REL);
        os_heap_remove(t);
        os_spin_unlock(&os_tl);
        uint32_t b     = os_bucket_of(addr);
        int      ready = 0;
        os_spin_lock(&os_buckets[b].lock);
        if (t->state == OS_BLOCKED && t->wait_seq == seq && t->wait_addr == addr) {
            os_bucket_remove(b, t);
            t->timed_out = 1;
            ready        = 1;
        }
        os_spin_unlock(&os_buckets[b].lock);
        if (ready) {
            os_sl_lock();
            struct os_core *wake = os_ready_locked(t);
            os_sl_unlock();
            if (wake && wake != os_this_core()) {
                os_send_resched(wake);
            }
        }
        if (__atomic_sub_fetch(&t->refs, 1, __ATOMIC_ACQ_REL) == 0) {
            /* its last reference: the block is freed in thread context, and
             * counted as dying, since os_reap uncounts every entry it takes */
            __atomic_add_fetch(&t->refs, 1, __ATOMIC_RELAXED);
            __atomic_add_fetch(&os_dying, 1, __ATOMIC_RELEASE);
            os_sl_lock();
            t->next      = os_reap_list;
            os_reap_list = t;
            os_sl_unlock();
        }
    }
}

/* --- the cores' records ---------------------------------------------------- */

static struct os_thr *os_thr_alloc(size_t stack);
static void           os_idle_main_fn(void *unused);
#if defined(OS_X86)
static int os_core_tables(struct os_core *c);
#endif

/* A record for the core with hardware id `hwid`: its idle thread, its
 * tables (x86) and the stack it starts on. 0 when memory runs out or the
 * table is full: the core is left out, and the others run without it. */
static struct os_core *os_core_new(uint64_t hwid) {
    if (os_ncores >= OS_MAX_CORES) {
        return 0;
    }
    struct os_core *c = &os_cores[os_ncores];
    memset(c, 0, sizeof *c);
    c->index = os_ncores;
    c->hwid  = hwid;
    c->state = OS_CORE_OFFLINE;
    struct os_thr *idle = os_thr_alloc(OS_IDLE_STACK);
#if defined(OS_CODE16)
    /* the boot stack is the idle stack under its first frame: os_ap_main's
     * frames are dead once it switches to the idle thread, for good, and
     * memory under 64 KiB is scarce */
    unsigned char *boot = idle ? (unsigned char *)((uintptr_t)idle->sp & ~(uintptr_t)15) - 16 : 0;
#else
    unsigned char *boot = (unsigned char *)mi_malloc_aligned(OS_BOOT_STACK, 16);
#endif
    int ok = idle && boot;
#if defined(OS_X86)
    ok = ok && os_core_tables(c);
#endif
    if (!ok) {
        if (idle) {
            os_thr_free(idle);
        }
#if !defined(OS_CODE16)
        mi_free(boot);
#endif
        return 0;
    }
#if defined(OS_UEFI_X86)
    c->fw_vec = mi_zalloc_aligned(os_vec_size ? os_vec_size : 64, 64);
    if (!c->fw_vec) {
        os_thr_free(idle);
        mi_free(boot);
        return 0;
    }
#endif
    idle->id     = 0;
    idle->entry  = os_idle_main_fn;
    idle->core   = c;
    idle->state  = OS_RUNNING;
    memcpy(idle->name, "idle", 5);
    c->idle      = idle;
    c->current   = idle;
#if defined(OS_CODE16)
    c->boot_top = boot;
#else
    c->boot_top = boot + OS_BOOT_STACK;
#endif
    __atomic_store_n(&os_ncores, os_ncores + 1, __ATOMIC_RELEASE);
    return c;
}

/* --- the tick -------------------------------------------------------------- */

static void os_core_stop(struct os_core *c);

#if defined(OS_X86) || defined(OS_UEFI_LA) || defined(OS_ARMRV)
/* The tick: wake the expired waits, then preempt a thread whose
 * quantum ran out when another is ready. Interrupts are off. The idle
 * thread takes new work itself when the interrupt returns. */
static void os_tick(struct os_core *c) {
    if (os_stop_here(c)) {
        os_core_stop(c);
    }
    os_timeouts();
    struct os_thr *cur = c->current;
    if (cur == c->idle) {
        return;
    }
    if (c->recall || os_pinned_away(cur, c) || (__atomic_load_n(&os_stopping, __ATOMIC_ACQUIRE) && cur != os_stop_keep)) {
        os_schedule(1, 0);
        return;
    }
    if (cur->slice > 1) {
        --cur->slice;
        return;
    }
    if (!os_work_for(c)) {
        cur->slice = OS_QUANTUM;
        return;
    }
    os_schedule(1, 0);
}
#endif

/* The boot core's switch after an interrupt of the firmware's (or the
 * scheduler's wake-up), taken only at a safe point: the
 * interrupted instruction `pc` is the image's, the firmware is at
 * TPL_APPLICATION, and no transition holds the core. A nested interrupt
 * during the TPL test (RestoreTPL enables interrupts) switches nothing.
 * Wrapped firmware interrupts: x86_64's gates, loongarch64's EENTRY,
 * aarch64's and riscv64's vectors (armrv_trap.h). */
#if defined(OS_UEFI_WRAP)
#if defined(OS_UEFI_X86)
static int os_pc_in_image(uintptr_t pc);
#else
static uintptr_t os_img_lo, os_img_hi; /* LoadedImage's range */

static int os_pc_in_image(uintptr_t pc) { return pc - os_img_lo < os_img_hi - os_img_lo; }

/* The image's range, read while boot services are up; 0 without the
 * protocol, and then the boot core is not preempted. */
static int os_img_range(void) {
    uintptr_t b = 0, s = 0;
    if (!os_uefi_image_range(&b, &s)) {
        return 0;
    }
    os_img_lo = b;
    os_img_hi = b + s;
    return 1;
}
#endif

static void os_fw_tail(struct os_core *c, uintptr_t pc, int forced) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE) || os_frozen || c->in_tail || os_uefi_exited
        || !os_pc_in_image(pc)) {
        return;
    }
    c->in_tail = 1;
    int low    = os_uefi_tpl_low();
    (void)os_irq_save();
#if defined(__aarch64__) && !defined(__ELF__)
    os_tls_set(c->current->tp); /* x18, as after any firmware call */
#endif
    c->in_tail = 0;
    if (!low) {
        return;
    }
#if defined(OS_UEFI_X86)
    if (os_crash_due(c)) {
        os_crash_take(c);
    }
#endif
    os_timeouts();
    struct os_thr *cur = c->current;
    int stop = __atomic_load_n(&os_stopping, __ATOMIC_ACQUIRE) && cur != os_stop_keep;
    if (cur == c->idle || (!os_work_for(c) && !stop)) {
        return;
    }
    if (forced || stop || os_counter() - cur->slice_t0 >= os_hz / 100) {
        os_schedule(1, 0);
    }
}
#endif

/* --- x86: the local APIC, interrupts and the timer ----------------------- */

#if defined(OS_X86)

#if defined(OS_CODE16)
/* the BIOS keeps the 8259s at 08h; 60h to 66h are the IVT's vectors for
 * programs, where 40h to 42h hold the BIOS's own pointers */
#define OS_VEC_PIT     0x08
#define OS_VEC_TICK    0x60
#define OS_VEC_RESCHED 0x61
#define OS_VEC_STOP    0x62
#else
#define OS_VEC_PIT     0x20 /* IRQ 0 after the 8259s are moved */
#define OS_VEC_TICK    0x40
#define OS_VEC_RESCHED 0x41
#define OS_VEC_STOP    0x42
#endif

static volatile uint32_t *os_lapic; /* xAPIC registers, or null in x2APIC mode */
static int                os_x2apic, os_have_lapic, os_no_tick;
static uint32_t           os_lapic_per_ms; /* the timer's counts per ms, measured once */
static os_spin            os_lapic_cal;

static uint32_t os_lapic_read(uint32_t off) {
    return os_x2apic ? (uint32_t)os_rdmsr(0x800 + off / 16) : os_lapic[off / 4];
}

static void os_lapic_write(uint32_t off, uint32_t v) {
    if (os_x2apic) {
        os_wrmsr(0x800 + off / 16, v);
    } else {
        os_lapic[off / 4] = v;
    }
}

/* The boot core's APIC mode, which every core takes (firmware enables
 * x2APIC on all cores or none); 0 without a local APIC. */
static int os_lapic_mode(void) {
    uint32_t r[4];
    os_cpuid(1, 0, r);
    os_have_lapic = (r[3] & (1u << 9)) != 0;
    if (os_have_lapic) {
        uint64_t base = os_rdmsr(0x1B);
        os_x2apic     = (base & (1u << 10)) != 0;
        os_lapic      = os_x2apic ? 0 : (volatile uint32_t *)(uintptr_t)(base & 0xFFFFF000u);
    }
    return os_have_lapic;
}

static uint32_t os_lapic_id(void) { return os_x2apic ? (uint32_t)os_rdmsr(0x802) : os_lapic_read(0x20) >> 24; }

#if defined(OS_CODE16)
/* The boot core's local APIC as the BIOS left it: its base MSR and the
 * registers the scheduler writes or a disable resets, by x2APIC MSR. */
static const uint16_t os_apic16_regs[8] = {0x80F, 0x808, 0x832, 0x835, 0x836, 0x837, 0x83E, 0x838};
static uint64_t       os_apic16_base;
static uint32_t       os_apic16_was[8];

extern const uint32_t os_ap16_page;

/* The local APIC in x2APIC mode, reached through MSRs, which real mode
 * has; its xAPIC registers are memory above 1 MiB. 0 where the processor
 * has no x2APIC: one core then, the BIOS's timer its tick. */
static int os_x2apic_on(void) {
    uint32_t r[4];
    os_cpuid(1, 0, r);
    if (!(r[2] & (1u << 21))) {
        os_have_lapic = 0;
        return 0;
    }
    uint64_t b     = os_rdmsr(0x1B);
    os_apic16_base = b | 1; /* bit 0 reserved: marks it taken */
    if ((b & 0xC00) != 0xC00) {
        /* enabled first: disabled to x2APIC in one write faults */
        os_wrmsr(0x1B, b | 0x800);
        os_wrmsr(0x1B, b | 0xC00);
    }
    /* xAPIC to x2APIC keeps every register */
    for (int i = 0; i < 8; ++i) {
        os_apic16_was[i] = (uint32_t)os_rdmsr(os_apic16_regs[i]);
    }
    os_x2apic = 1;
    os_lapic  = 0;
    return 1;
}

/* The boot core's local APIC back to the BIOS's: x2APIC leaves only
 * through disabled, which resets the registers, so an xAPIC one gets them
 * again through its page (unreal mode reaches it). Interrupts off. */
static void os_apic16_restore(void) {
    if (!os_apic16_base) {
        return;
    }
    uint64_t b = os_apic16_base & ~(uint64_t)1;
    if ((b & 0xC00) == 0xC00) {
        for (int i = 0; i < 8; ++i) {
            os_wrmsr(os_apic16_regs[i], os_apic16_was[i]);
        }
        return;
    }
    os_wrmsr(0x1B, b & ~(uint64_t)0xC00);
    os_wrmsr(0x1B, b);
    if (b & 0x800) {
        volatile uint32_t *page = (volatile uint32_t *)(uintptr_t)(b & 0xFFFFF000u);
        for (int i = 0; i < 8; ++i) {
            page[(os_apic16_regs[i] - 0x800u) * 4u] = os_apic16_was[i];
        }
    }
}
#endif

/* The NMI of a stop (os_stop_others), from the NMI stub. 1 while the core
 * holds or takes a spinlock (os_spin_lock): the stub returns, and the core
 * leaves at its next look at the stop, its locks released. Otherwise, on a
 * core UEFI's MP Services lent, before ExitBootServices: the thread it
 * interrupted is dropped, and the stub loads the firmware context
 * os_core_loop saved, which puts the firmware's state back and returns to
 * MP Services; 1 when the core has no such context (it is between lending
 * and its idle thread, or already on its way back). 0 where the scheduler
 * owns the core: it halts for good. Found by APIC id, not the thread
 * register, which the NMI may catch half switched. No vector registers:
 * the return path must leave the interrupted code's as they were. */
__attribute__((used, target("general-regs-only"))) uintptr_t os_nmi_leave(void) {
    uint32_t        id = os_lapic_id();
    struct os_core *c  = 0;
    for (uint32_t i = 0; i < os_ncores; ++i) {
        if (os_cores[i].hwid == id) {
            c = &os_cores[i];
            break;
        }
    }
    if (c && c->spins) {
        return 1;
    }
#if defined(OS_UEFI_X86)
    if (!os_uefi_exited) {
        if (!c || c == OS_BSP) {
            return 1; /* the boot core: no stop sends it one */
        }
        void *sp = __atomic_exchange_n(&c->fw_sp, (void *)0, __ATOMIC_ACQ_REL);
        return sp ? (uintptr_t)sp : 1;
    }
#endif
    return 0;
}

/* An interprocessor interrupt: `low` is the ICR's low word (vector and
 * delivery mode). Interrupts off: xAPIC's ICR is two writes. */
static void os_ipi(uint32_t id, uint32_t low) {
    if (os_x2apic) {
        os_wrmsr(0x830, (uint64_t)id << 32 | low);
        return;
    }
    os_lapic_write(0x310, id << 24);
    os_lapic_write(0x300, low);
    for (uint32_t i = 0; i < 1000000 && (os_lapic_read(0x300) & (1u << 12)); ++i) {
        os_pause();
    }
}

/* Whether an IPI can name APIC id `id`: an xAPIC destination is 8 bits,
 * 255 is the broadcast and 256 and up would wrap. */
static int os_apic_reachable(uint32_t id) { return os_x2apic || id <= 254; }

static void os_send_resched(struct os_core *c) {
    if (os_have_lapic && c && __atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE) {
        os_ipi(c->hwid, OS_VEC_RESCHED);
    }
}

static void os_send_stop(struct os_core *c) { os_ipi((uint32_t)c->hwid, OS_VEC_STOP); }

/* At least `us` microseconds on the counter, whose rate the scheduler has
 * before it starts. */
static void os_delay_us(uint64_t us) {
    uint64_t t0 = os_counter(), span = os_hz / 1000000u * us + os_hz % 1000000u * us / 1000000u + 1;
    while (os_counter() - t0 < span) {
        os_pause();
    }
}

/* The interrupt stubs: the vector, then the common entry, which saves every
 * general register and the vector state (on x86_64 after moving from the
 * IST stack to the interrupted stack, below its red zone, so a switch from
 * the handler leaves nothing on the core's interrupt stack and the thread
 * may resume on another core), calls os_irq(vector, saved registers) and
 * returns from the interrupt. cld first: DF may be set where it struck
 * (nolibc's memmove). The NMI stub returns at once unless the cores are
 * being stopped; then a core MP Services lent goes back to the firmware
 * (os_nmi_leave) and any other halts for good. */
#if defined(__x86_64__)
#define OS_IRQ_STUB(v) ".globl os_irq_" #v "\nos_irq_" #v ":\n  pushq $" #v "\n  jmp os_irq_common\n"
__asm__(".text\n" OS_IRQ_STUB(0x20) OS_IRQ_STUB(0x40) OS_IRQ_STUB(0x41) OS_IRQ_STUB(0x42)
        ".globl os_irq_spurious\nos_irq_spurious:\n  iretq\n"
        ".globl os_irq_nmi\nos_irq_nmi:\n  cmpl $0, os_stopping(%rip)\n  je 1f\n"
        "  pushq %rax\n  pushq %rcx\n  pushq %rdx\n  pushq %rsi\n  pushq %rdi\n"
        "  pushq %r8\n  pushq %r9\n  pushq %r10\n  pushq %r11\n  pushq %rbx\n"
        "  movq %rsp, %rbx\n  andq $-16, %rsp\n  subq $32, %rsp\n  call os_nmi_leave\n  movq %rbx, %rsp\n"
        "  testq %rax, %rax\n  jz 2f\n  cmpq $1, %rax\n  je 3f\n"
        /* the frame returns to os_ctx_load on the firmware context's stack,
         * interrupts off; the iretq ends the NMI's blocking too */
        "  leaq os_ctx_load(%rip), %rcx\n  movq %rcx, 80(%rsp)\n  andq $-513, 96(%rsp)\n  movq %rax, 104(%rsp)\n"
        "  addq $80, %rsp\n  iretq\n"
        "2:\n  cli\n  hlt\n  jmp 2b\n"
        "3:\n  popq %rbx\n  popq %r11\n  popq %r10\n  popq %r9\n  popq %r8\n"
        "  popq %rdi\n  popq %rsi\n  popq %rdx\n  popq %rcx\n  popq %rax\n"
        "1:\n  iretq\n"
        "os_irq_common:\n"
        "  cld\n"
        "  pushq %rax\n  pushq %rcx\n"
        "  movq 48(%rsp), %rax\n  subq $128, %rax\n  andq $-16, %rax\n  subq $64, %rax\n"
        "  movq 0(%rsp), %rcx\n  movq %rcx, 0(%rax)\n  movq 8(%rsp), %rcx\n  movq %rcx, 8(%rax)\n"
        "  movq 16(%rsp), %rcx\n  movq %rcx, 16(%rax)\n  movq 24(%rsp), %rcx\n  movq %rcx, 24(%rax)\n"
        "  movq 32(%rsp), %rcx\n  movq %rcx, 32(%rax)\n  movq 40(%rsp), %rcx\n  movq %rcx, 40(%rax)\n"
        "  movq 48(%rsp), %rcx\n  movq %rcx, 48(%rax)\n  movq 56(%rsp), %rcx\n  movq %rcx, 56(%rax)\n"
        "  movq %rax, %rsp\n  popq %rcx\n  popq %rax\n"
        "  pushq %rax\n  pushq %rbx\n  pushq %rcx\n  pushq %rdx\n  pushq %rsi\n  pushq %rdi\n  pushq %rbp\n"
        "  pushq %r8\n  pushq %r9\n  pushq %r10\n  pushq %r11\n  pushq %r12\n  pushq %r13\n  pushq %r14\n  pushq %r15\n"
        "  movq %rsp, %rbx\n"
        "  subq os_vec_stack(%rip), %rsp\n  andq $-64, %rsp\n  movq %rsp, %r12\n"
        "  movl os_xcr0_lo(%rip), %eax\n  movl os_xcr0_hi(%rip), %edx\n"
        /* XRSTOR faults on a header XSAVE does not write (XCOMP_BV and the
         * reserved bytes), and this area is the interrupted stack's: zero
         * bytes 512-575 first */
        "  cmpl $3, os_vec_kind(%rip)\n  je 2f\n"
        "  cmpl $2, os_vec_kind(%rip)\n  jne 1f\n"
        "  xorl %ecx, %ecx\n  movq %rcx, 512(%r12)\n  movq %rcx, 520(%r12)\n  movq %rcx, 528(%r12)\n"
        "  movq %rcx, 536(%r12)\n  movq %rcx, 544(%r12)\n  movq %rcx, 552(%r12)\n  movq %rcx, 560(%r12)\n"
        "  movq %rcx, 568(%r12)\n  xsave64 (%r12)\n  jmp 2f\n1:\n  fxsave64 (%r12)\n2:\n"
        "  movq 120(%rbx), %rdi\n  movq %rdi, %rcx\n  movq %rbx, %rsi\n  movq %rbx, %rdx\n  subq $32, %rsp\n  call os_irq\n"
        "  movl os_xcr0_lo(%rip), %eax\n  movl os_xcr0_hi(%rip), %edx\n"
        "  cmpl $3, os_vec_kind(%rip)\n  je 4f\n"
        "  cmpl $2, os_vec_kind(%rip)\n  jne 3f\n  xrstor64 (%r12)\n  jmp 4f\n3:\n  fxrstor64 (%r12)\n4:\n"
        "  movq %rbx, %rsp\n"
        "  popq %r15\n  popq %r14\n  popq %r13\n  popq %r12\n  popq %r11\n  popq %r10\n  popq %r9\n  popq %r8\n"
        "  popq %rbp\n  popq %rdi\n  popq %rsi\n  popq %rdx\n  popq %rcx\n  popq %rbx\n  popq %rax\n"
        "  addq $8, %rsp\n  iretq\n");
#define OS_FRAME_RIP 16 /* the interrupted RIP, in words above the saved registers */
#elif defined(OS_CODE16)
/* Real mode: a vector's entry is CS:IP in the IVT, the CPU pushes FLAGS,
 * CS and IP at SS:SP. IRQ 0's stub first runs the BIOS's handler (its end
 * of interrupt, its tick count, int 1Ch) as if the interrupt had gone
 * there. Code that is not the program's (CS another segment: the BIOS,
 * mid-call, maybe on a stack of its own) is never switched out: the stub
 * returns, ending a local APIC vector first, and the tick or the wake-up
 * is seen at the next one. Else the registers and segments go on the
 * thread's stack, DS and ES are 0 for compiled code, and os_irq runs; no
 * vector state is saved (see the 16-bit notes). A stop's NMI halts a core
 * outside the program's code at once (it holds no spinlock there); in the
 * program's code it asks os_nmi_leave; any other NMI goes to the BIOS's
 * handler. The BIOS's vectors are kept in the code segment, the one
 * segment a stub can name whatever DS is. */
#define OS_IRQ16_STUB(v) "os_irq16_" #v ":\n  pushw $" #v "\n  jmp os_irq16_common\n"
__asm__(".section .text.os_irq16,\"ax\",@progbits\n.p2align 2\n"
        "os_int8_old:\n  .long 0\n"
        "os_int2_old:\n  .long 0\n"
        "os_irq16_0x08:\n  pushfw\n  lcallw *%cs:os_int8_old\n  pushw $0x08\n  jmp os_irq16_common\n"
        OS_IRQ16_STUB(0x60) OS_IRQ16_STUB(0x61) OS_IRQ16_STUB(0x62)
        "os_irq16_spurious:\n  iretw\n"
        "os_irq16_nmi:\n"
        "  pushw %ds\n  pushl %eax\n  xorw %ax, %ax\n  movw %ax, %ds\n  cmpl $0, os_stopping\n"
        "  popl %eax\n  popw %ds\n  jne 1f\n"
        "  ljmpw *%cs:os_int2_old\n"
        "1:\n  pushw %bp\n  movw %sp, %bp\n  pushw %ax\n  movw %cs, %ax\n  cmpw %ax, %ss:4(%bp)\n  popw %ax\n  popw %bp\n"
        "  jne 2f\n"
        "  pushal\n  pushw %ds\n  pushw %es\n  xorw %ax, %ax\n  movw %ax, %ds\n  movw %ax, %es\n"
        "  movl %esp, %ebx\n  andl $-16, %esp\n  calll os_nmi_leave\n  movl %ebx, %esp\n"
        "  testl %eax, %eax\n  jz 2f\n"
        "  popw %es\n  popw %ds\n  popal\n  iretw\n"
        "2:\n  cli\n  hlt\n  jmp 2b\n"
        "os_irq16_common:\n"
        "  pushw %bp\n  movw %sp, %bp\n  pushw %ax\n  movw %cs, %ax\n  cmpw %ax, %ss:6(%bp)\n  popw %ax\n  popw %bp\n"
        "  jne 8f\n"
        "  cld\n  pushal\n  pushw %ds\n  pushw %es\n  pushw %fs\n  pushw %gs\n"
        "  xorw %ax, %ax\n  movw %ax, %ds\n  movw %ax, %es\n"
        "  movzwl %sp, %esp\n  movl %esp, %ebx\n  andl $-16, %esp\n"
        "  movzwl 40(%ebx), %eax\n  subl $8, %esp\n  pushl %ebx\n  pushl %eax\n  calll os_irq\n"
        "  movl %ebx, %esp\n  popw %gs\n  popw %fs\n  popw %es\n  popw %ds\n  popal\n  addw $2, %sp\n  iretw\n"
        "8:\n  pushw %bp\n  movw %sp, %bp\n  cmpw $0x08, %ss:2(%bp)\n  popw %bp\n  je 9f\n"
        "  pushl %eax\n  pushl %ecx\n  pushl %edx\n  movl $0x80B, %ecx\n  xorl %eax, %eax\n  xorl %edx, %edx\n  wrmsr\n"
        "  popl %edx\n  popl %ecx\n  popl %eax\n"
        "9:\n  addw $2, %sp\n  iretw\n");
void os_irq16_0x08(void);
void os_irq16_0x60(void);
void os_irq16_0x61(void);
void os_irq16_0x62(void);
void os_irq16_spurious(void);
void os_irq16_nmi(void);

static uint16_t os_cs16(void) {
    uint16_t cs;
    __asm__ volatile("movw %%cs, %0" : "=r"(cs));
    return cs;
}

/* IVT entry `vec` to the stub at `fn`, an offset in this code segment. */
static void os_ivt_set(unsigned int vec, void (*fn)(void)) {
    *(volatile uint32_t *)(uintptr_t)(vec * 4) = (uint32_t)os_cs16() << 16 | (uint16_t)(uintptr_t)fn;
}

/* the BIOS's own vectors 08h, 02h, 60h, 61h, 62h and FFh, put back at the end */
static const uint8_t os_ivt_vecs[6] = {8, 2, OS_VEC_TICK, OS_VEC_RESCHED, OS_VEC_STOP, 0xFF};
static uint32_t      os_ivt_was[6];
static int           os_ivt_hooked;

/* The program's vectors in the IVT, which every core uses: IRQ 0 chained,
 * NMI, the local APIC's tick, wake-up, stop and spurious vectors. The
 * BIOS's IRQ 0 and NMI vectors go to the code segment first, for the stubs.
 * Interrupts off. */
static void os_ivt_hook(void) {
    if (!os_ivt_hooked) {
        os_ivt_hooked = 1;
        for (int i = 0; i < 6; ++i) {
            os_ivt_was[i] = *(volatile uint32_t *)(uintptr_t)(os_ivt_vecs[i] * 4u);
        }
        __asm__ volatile("movl %0, %%cs:os_int8_old\n  movl %1, %%cs:os_int2_old" ::"r"(os_ivt_was[0]), "r"(os_ivt_was[1])
                         : "memory");
        os_ivt_set(8, os_irq16_0x08);
        os_ivt_set(2, os_irq16_nmi);
    }
    os_ivt_set(OS_VEC_TICK, os_irq16_0x60);
    os_ivt_set(OS_VEC_RESCHED, os_irq16_0x61);
    os_ivt_set(OS_VEC_STOP, os_irq16_0x62);
    os_ivt_set(0xFF, os_irq16_spurious);
}
#else
#define OS_IRQ_STUB(v)                                                                                                 \
    ".globl " OS_SYM(os_irq_##v) "\n" OS_SYM(os_irq_##v) ":\n  pushl $" #v "\n  jmp " OS_SYM(os_irq_common) "\n"
__asm__(".text\n" OS_IRQ_STUB(0x20) OS_IRQ_STUB(0x40) OS_IRQ_STUB(0x41) OS_IRQ_STUB(0x42)
        ".globl " OS_SYM(os_irq_spurious) "\n" OS_SYM(os_irq_spurious) ":\n  iretl\n"
        ".globl " OS_SYM(os_irq_nmi) "\n" OS_SYM(os_irq_nmi) ":\n  cmpl $0, " OS_SYM(os_stopping) "\n  je 1f\n"
        "  pushal\n  movl %esp, %ebx\n  andl $-16, %esp\n  call " OS_SYM(os_nmi_leave) "\n  movl %ebx, %esp\n"
        "  testl %eax, %eax\n  jz 2f\n  cmpl $1, %eax\n  je 3f\n"
        /* no stack switch in a same-level iretl: the frame goes under the
         * firmware context, and returns to os_ctx_load, interrupts off */
        "  movl 36(%esp), %ecx\n  movl 40(%esp), %edx\n  andl $-513, %edx\n  leal -12(%eax), %esp\n"
        "  movl $" OS_SYM(os_ctx_load) ", 0(%esp)\n  movl %ecx, 4(%esp)\n  movl %edx, 8(%esp)\n  iretl\n"
        "2:\n  cli\n  hlt\n  jmp 2b\n"
        "3:\n  popal\n"
        "1:\n  iretl\n"
        OS_SYM(os_irq_common) ":\n"
        "  cld\n  pushal\n  movl %esp, %ebx\n"
        "  subl " OS_SYM(os_vec_stack) ", %esp\n  andl $-64, %esp\n  movl %esp, %esi\n"
        "  movl " OS_SYM(os_xcr0_lo) ", %eax\n  movl " OS_SYM(os_xcr0_hi) ", %edx\n"
        "  cmpl $3, " OS_SYM(os_vec_kind) "\n  je 3f\n"
        "  cmpl $2, " OS_SYM(os_vec_kind) "\n  jne 1f\n"
        "  xorl %ecx, %ecx\n  movl $16, %edi\n"
        "7:\n  movl %ecx, 508(%esi,%edi,4)\n  decl %edi\n  jnz 7b\n"
        "  xsave (%esi)\n  jmp 3f\n"
        "1:\n  cmpl $1, " OS_SYM(os_vec_kind) "\n  jne 2f\n  fxsave (%esi)\n  jmp 3f\n2:\n  fnsave (%esi)\n3:\n"
        "  subl $8, %esp\n  pushl %ebx\n  pushl 32(%ebx)\n  call " OS_SYM(os_irq) "\n  addl $16, %esp\n"
        "  movl " OS_SYM(os_xcr0_lo) ", %eax\n  movl " OS_SYM(os_xcr0_hi) ", %edx\n"
        "  cmpl $3, " OS_SYM(os_vec_kind) "\n  je 6f\n"
        "  cmpl $2, " OS_SYM(os_vec_kind) "\n  jne 4f\n  xrstor (%esi)\n  jmp 6f\n"
        "4:\n  cmpl $1, " OS_SYM(os_vec_kind) "\n  jne 5f\n  fxrstor (%esi)\n  jmp 6f\n5:\n  frstor (%esi)\n6:\n"
        "  movl %ebx, %esp\n  popal\n  addl $4, %esp\n  iretl\n");
#define OS_FRAME_RIP 9
#endif

#if !defined(OS_CODE16)
void os_irq_0x20(void);
void os_irq_0x40(void);
void os_irq_0x41(void);
void os_irq_0x42(void);
void os_irq_spurious(void);
void os_irq_nmi(void);
#endif

/* The 8259s moved to 0x20 and 0x28 and masked: a BIOS leaves IRQ 0 on the
 * double-fault vector. */
static void os_pic_quiet(void) {
    os_outb(0x20, 0x11);
    os_outb(0xA0, 0x11);
    os_outb(0x21, 0x20);
    os_outb(0xA1, 0x28);
    os_outb(0x21, 0x04);
    os_outb(0xA1, 0x02);
    os_outb(0x21, 0x01);
    os_outb(0xA1, 0x01);
    os_outb(0x21, 0xFF);
    os_outb(0xA1, 0xFF);
}

/* This core's local APIC on, in the boot core's mode, and its timer at
 * 1 kHz on vector 0x40. Counts per ms: the crystal's rate when CPUID gives
 * it, else measured once against the counter over 10 ms (by the first core
 * that asks; every core's timer runs off the same clock). A timer slower
 * than 100 counts per ms is none. */
static void os_lapic_on(struct os_core *c) {
    uint64_t base = os_rdmsr(0x1B);
    if (!(base & (1u << 11))) {
        os_wrmsr(0x1B, base |= 1u << 11);
    }
    if (os_x2apic && !(base & (1u << 10))) {
        os_wrmsr(0x1B, base | (1u << 10));
    }
    os_lapic_write(0xF0, 0x1FF); /* enabled, spurious vector 0xFF */
    os_lapic_write(0x80, 0);     /* accept every priority */
    os_lapic_write(0x3E0, 0x3);  /* divide by 16 */
    uint32_t per_ms = __atomic_load_n(&os_lapic_per_ms, __ATOMIC_ACQUIRE);
    if (!per_ms) {
        os_spin_lock_raw(&os_lapic_cal);
        per_ms = os_lapic_per_ms;
        if (!per_ms) {
            uint32_t r[4];
            os_cpuid(0, 0, r);
            if (r[0] >= 0x15) {
                os_cpuid(0x15, 0, r);
                if (r[1] && r[2]) {
                    per_ms = r[2] / 16 / 1000;
                }
            }
            if (!per_ms) {
                uint64_t span = os_hz / 100, t0;
                os_lapic_write(0x320, 1u << 16); /* masked */
                os_lapic_write(0x380, 0xFFFFFFFFu);
                t0 = os_counter();
                while (os_counter() - t0 < span) {
                }
                per_ms = (0xFFFFFFFFu - os_lapic_read(0x390)) / 10;
            }
            if (per_ms < 100) {
                per_ms = 1;
            }
            __atomic_store_n(&os_lapic_per_ms, per_ms, __ATOMIC_RELEASE);
        }
        os_spin_unlock_raw(&os_lapic_cal);
    }
    if (per_ms >= 100) {
        os_lapic_write(0x320, OS_VEC_TICK | (1u << 17)); /* periodic */
        os_lapic_write(0x380, per_ms * OS_TICK_MS);
        c->ticks = 1;
    }
}

/* --- x86: per-core descriptor tables ------------------------------------- */

struct __attribute__((packed)) os_xdtr {
    uint16_t  limit;
    uintptr_t base;
};

#if defined(__x86_64__)
struct __attribute__((packed)) os_tss64 {
    uint32_t r0;
    uint64_t rsp[3];
    uint64_t r1;
    uint64_t ist[7];
    uint64_t r2;
    uint16_t r3;
    uint16_t iomap;
};
#define OS_IST_FAULT 16384u
#define OS_IST_IRQ   8192u
#define OS_IST_NMI   4096u
#endif

/* The boot core's tables and control registers when the scheduler
 * started: every core copies them. */
static struct os_xdtr os_bsp_gdtr;
static uint16_t       os_bsp_cs, os_bsp_ss, os_bsp_ds;
static uintptr_t      os_bsp_cr0, os_bsp_cr3, os_bsp_cr4;
static void          *os_own_idt; /* x86_rt.c's table of 256 gates */

static uintptr_t os_rd_cr0(void) {
    uintptr_t v;
    __asm__ volatile("mov %%cr0, %0" : "=r"(v));
    return v;
}
static uintptr_t os_rd_cr3(void) {
    uintptr_t v;
    __asm__ volatile("mov %%cr3, %0" : "=r"(v));
    return v;
}
static uintptr_t os_rd_cr4(void) {
    uintptr_t v;
    __asm__ volatile("mov %%cr4, %0" : "=r"(v));
    return v;
}
static void os_wr_cr0(uintptr_t v) { __asm__ volatile("mov %0, %%cr0" ::"r"(v) : "memory"); }
static void os_wr_cr3(uintptr_t v) { __asm__ volatile("mov %0, %%cr3" ::"r"(v) : "memory"); }
static void os_wr_cr4(uintptr_t v) { __asm__ volatile("mov %0, %%cr4" ::"r"(v) : "memory"); }

/* --- x86_64: guard pages ---------------------------------------------------
 *
 *   Where sys owns the page tables (an x86_64 image with no firmware, and
 *   UEFI after ExitBootServices) a thread's block starts with a page that
 *   is marked not present, under the canary: the first access past the
 *   stack faults on the spot. The fault arrives on the core's fault stack
 *   (IST 1), never the overflowed one, and the #PF stub hands its address
 *   to os_guard_fault. Before ExitBootServices the tables are the
 *   firmware's, and the canary alone catches an overflow, at the thread's
 *   next switch.
 *
 *   Owning the tables: the top-level table is copied into a page of sys's
 *   below 4 GiB (every core loads it as CR3: 32-bit code does on an AP's
 *   way into long mode), and a lower table is copied the first time an
 *   entry of it changes, so a table the loader or the firmware built is
 *   only ever read: it may sit in a page they made read-only. A copy's
 *   parent entry carries OS_PTE_MINE (a bit the CPU ignores). A 1 GiB or
 *   2 MiB mapping is split into pages of the next size down, every other
 *   page mapped as before, so other cores' stale large entries stay right
 *   for all but the guard: os_switch drops the entry that covers a thread's
 *   guard before the thread runs. A not-present entry is never cached, so
 *   marking the page present again before the block is freed needs no
 *   flush. The tables map memory one to one. */
#if defined(__x86_64__)
#define OS_GUARD     4096u
#define OS_PTE_ADDR  0x000FFFFFFFFFF000ull
#define OS_PTE_LARGE 0x80u
#define OS_PTE_MINE  0x200u
#define OS_PT_SPARES 4
static os_spin   os_pt_lock;
static uint64_t *os_pt_root; /* sys's top-level table, once it owns the tables */

static int os_guard_owned(void) { return os_pt_root != 0; }

/* Threads made before sys owned the tables (UEFI before ExitBootServices):
 * their block's first page is kept for a guard, unmapped by os_guard_all
 * when sys takes the tables. Under os_pt_lock. */
static struct os_thr *os_guard_wait;

/* A copy of the table at `from` (paging level `level`, 1 for 4 KiB
 * entries) in `to`: no entry of it names a table of sys's yet. */
static void os_pt_copy(uint64_t *to, const uint64_t *from, int level) {
    for (int i = 0; i < 512; ++i) {
        uint64_t e = from[i];
        int      leaf = level == 1 || (level <= 3 && (e & OS_PTE_LARGE));
        to[i]         = leaf ? e : e & ~(uint64_t)OS_PTE_MINE;
    }
}

/* Makes the tables sys's from here on: the top-level one copied into
 * `page` (or one from the heap), loaded on this core and handed to every
 * core started later. 0 when the page is not below 4 GiB. Interrupts off,
 * on the boot core, with no other core running a thread. */
static int os_pt_take(void *page) {
    if (os_pt_root) {
        return 1;
    }
    void *p = page ? page : mi_malloc_aligned(4096, 4096);
    if (!p || (uintptr_t)p > 0xFFFFF000u) {
        if (p != page) {
            mi_free(p);
        }
        return 0;
    }
    uintptr_t cr3 = os_rd_cr3();
    os_pt_copy((uint64_t *)p, (const uint64_t *)(uintptr_t)(cr3 & OS_PTE_ADDR), (os_rd_cr4() & (1u << 12)) ? 5 : 4);
    os_pt_root = (uint64_t *)p;
    os_bsp_cr3 = (uintptr_t)p | (cr3 & 0xFFF);
    os_wr_cr3(os_bsp_cr3);
    return 1;
}

/* The 4 KiB entry that maps `va` in sys's tables, copying each table on
 * the way that is not sys's yet and splitting a larger mapping, each into
 * a zeroed page of `spare` (one used is set to null). Null when `va` is
 * not mapped, or the walk needs a spare that is not there. With os_pt_lock
 * held. */
static uint64_t *os_pte_of(uintptr_t va, uint64_t **spare) {
    int       levels = (os_rd_cr4() & (1u << 12)) ? 5 : 4;
    uint64_t *t      = os_pt_root;
    for (int l = levels; l > 1; --l) {
        uint64_t *e = &t[(va >> (12 + 9 * (l - 1))) & 511];
        int       large = l <= 3 && (*e & OS_PTE_LARGE);
        if (!(*e & 1)) {
            return 0;
        }
        if (large || !(*e & OS_PTE_MINE)) {
            uint64_t *n = 0;
            for (int i = 0; i < OS_PT_SPARES && !n; ++i) {
                n        = spare[i];
                spare[i] = 0;
            }
            if (!n) {
                return 0;
            }
            uint64_t big = *e;
            if (large) {
                uint64_t span  = 1ull << (12 + 9 * (l - 2)); /* a child's size */
                uint64_t base  = big & OS_PTE_ADDR & ~(span * 512 - 1);
                uint64_t attrs = big & 0xFFF0000000000FFFull;
                uint64_t pat   = big & 0x1000u; /* a large entry's PAT bit */
                for (uint64_t i = 0; i < 512; ++i) {
                    /* a 4 KiB entry has its PAT bit where a large one has PS */
                    n[i] = l == 2 ? (base + i * span) | (attrs & ~(uint64_t)OS_PTE_LARGE) | (pat ? OS_PTE_LARGE : 0)
                                  : (base + i * span) | attrs | pat;
                }
                /* the leaves keep the mapping's rights and caching */
                *e = (uint64_t)(uintptr_t)n | 0x7u | OS_PTE_MINE;
            } else {
                os_pt_copy(n, (const uint64_t *)(uintptr_t)(big & OS_PTE_ADDR), l - 1);
                *e = (big & ~OS_PTE_ADDR) | (uint64_t)(uintptr_t)n | OS_PTE_MINE;
            }
        }
        t = (uint64_t *)(uintptr_t)(*e & OS_PTE_ADDR);
    }
    return &t[(va >> 12) & 511];
}

/* Marks the page at `pg` present or not; 0 when it cannot (os_pte_of). */
static int os_guard_mark(uintptr_t pg, int present, uint64_t **spare) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_pt_lock);
    uint64_t *e = os_pte_of(pg, spare);
    if (e) {
        *e = present ? *e | 1 : *e & ~(uint64_t)1;
        __asm__ volatile("invlpg (%0)" ::"r"(pg) : "memory");
    }
    os_spin_unlock(&os_pt_lock);
    os_irq_restore(f);
    return e != 0;
}

/* Zeroed pages for tables a walk copies or splits, linked through their
 * first word; under os_pt_lock. Filled ahead where nothing may allocate:
 * the frozen ExitBootServices window (os_thread_ebs_before). */
static uint64_t *os_pt_pool;
static uint32_t  os_pt_pool_n;

static void os_pt_pool_put(uint64_t *pg) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_pt_lock);
    pg[0]        = (uint64_t)(uintptr_t)os_pt_pool;
    os_pt_pool   = pg;
    os_pt_pool_n += 1;
    os_spin_unlock(&os_pt_lock);
    os_irq_restore(f);
}

static uint64_t *os_pt_pool_take(void) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_pt_lock);
    uint64_t *pg = os_pt_pool;
    if (pg) {
        os_pt_pool = (uint64_t *)(uintptr_t)pg[0];
        os_pt_pool_n -= 1;
        pg[0] = 0;
    }
    os_spin_unlock(&os_pt_lock);
    os_irq_restore(f);
    return pg;
}

/* Takes the page at `pg` out of the map: 1 when it is the thread's guard
 * now. The tables a walk needs come from the pool, else, with `alloc`,
 * from the heap before the lock, and only when the first try needed one;
 * the ones not used go to the pool. */
static int os_guard_set(unsigned char *pg, int alloc) {
    uint64_t *spare[OS_PT_SPARES] = {0};
    if (os_guard_mark((uintptr_t)pg, 0, spare)) {
        return 1;
    }
    int ok = 1;
    for (int i = 0; i < OS_PT_SPARES; ++i) {
        spare[i] = os_pt_pool_take();
        if (!spare[i] && alloc) {
            spare[i] = (uint64_t *)mi_zalloc_aligned(4096, 4096);
        }
        ok = ok && spare[i];
    }
    ok = ok && os_guard_mark((uintptr_t)pg, 0, spare);
    for (int i = 0; i < OS_PT_SPARES; ++i) {
        if (spare[i]) {
            os_pt_pool_put(spare[i]);
        }
    }
    return ok;
}

/* Before ExitBootServices, while the heap may still be waited for: pages
 * for every waiting thread's walk at the exit, so os_guard_all allocates
 * nothing in the frozen window. */
static void os_pt_pool_fill(void) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_pt_lock);
    uint32_t want = OS_PT_SPARES;
    for (struct os_thr *t = os_guard_wait; t; t = t->guard_next) {
        want += OS_PT_SPARES;
    }
    want = want > os_pt_pool_n ? want - os_pt_pool_n : 0;
    os_spin_unlock(&os_pt_lock);
    os_irq_restore(f);
    while (want--) {
        uint64_t *pg = (uint64_t *)mi_zalloc_aligned(4096, 4096);
        if (!pg) {
            return;
        }
        os_pt_pool_put(pg);
    }
}

/* `t`'s guard page out of the map now, or at os_guard_all if sys does not
 * own the tables yet. */
static void os_guard_new(struct os_thr *t) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_pt_lock);
    int now = os_guard_owned();
    if (!now) {
        t->guard_next = os_guard_wait;
        os_guard_wait = t;
    }
    os_spin_unlock(&os_pt_lock);
    os_irq_restore(f);
    /* a page that stays mapped is a canary's slack, not a failure */
    if (now && os_guard_set((unsigned char *)t->block, 1)) {
        t->guard = (unsigned char *)t->block;
    }
}

/* Off os_guard_wait, before the block is freed. */
static void os_guard_forget(struct os_thr *t) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_pt_lock);
    for (struct os_thr **pp = &os_guard_wait; *pp; pp = &(*pp)->guard_next) {
        if (*pp == t) {
            *pp = t->guard_next;
            break;
        }
    }
    os_spin_unlock(&os_pt_lock);
    os_irq_restore(f);
}

/* Right after os_pt_take: every thread on os_guard_wait gets its guard,
 * from the pool only: inside the frozen ExitBootServices window a heap
 * wait would switch threads. No other core runs a thread yet. */
__attribute__((unused)) static void os_guard_all(void) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_pt_lock);
    struct os_thr *t = os_guard_wait;
    os_guard_wait    = 0;
    os_spin_unlock(&os_pt_lock);
    os_irq_restore(f);
    for (; t; t = t->guard_next) {
        if (os_guard_set((unsigned char *)t->block, 0)) {
            t->guard = (unsigned char *)t->block;
        }
    }
}

/* x86_rt.c's #PF stub, on the core's fault stack, with the faulting
 * address: one inside the running thread's guard page is that thread's
 * stack overflow. Returns for any other fault. */
static void os_guard_fault(uintptr_t addr) {
    struct os_thr *t = os_self();
    if (t && t->guard && addr - (uintptr_t)t->guard < OS_GUARD) {
        os_overflow(t, 1);
    }
}
#endif

static void os_bsp_snapshot(void) {
    __asm__ volatile("sgdt %0" : "=m"(os_bsp_gdtr));
    __asm__ volatile("mov %%cs, %0" : "=r"(os_bsp_cs));
    __asm__ volatile("mov %%ss, %0" : "=r"(os_bsp_ss));
    __asm__ volatile("mov %%ds, %0" : "=r"(os_bsp_ds));
    os_bsp_cr0 = os_rd_cr0();
    os_bsp_cr3 = os_rd_cr3();
    os_bsp_cr4 = os_rd_cr4();
}

/* A GDT for core `c`: the boot core's copied, so a selector a preempted
 * thread saved means the same on whichever core resumes it, and on x86_64
 * a TSS of the core's own appended (a TSS descriptor is marked busy when
 * loaded, so no two cores share one) with its three interrupt stacks:
 * IST 1 the CPU faults, IST 2 the scheduler's interrupts, IST 3 NMI, the
 * numbers x86_rt.c's own IDT uses. i686 has no IST: its copy keeps the
 * thread register's descriptor (os_tls_set writes the loaded table's). */
static int os_core_tables(struct os_core *c) {
#if defined(OS_CODE16)
    (void)c; /* real mode: the IVT at 0, which every core has */
    return 1;
#endif
    size_t old = ((size_t)os_bsp_gdtr.limit + 1 + 7) & ~(size_t)7;
#if defined(__x86_64__)
    size_t         n   = old + 16;
    unsigned char *g   = (unsigned char *)mi_zalloc_aligned(n, 16);
    unsigned char *tss = (unsigned char *)mi_zalloc_aligned(sizeof(struct os_tss64), 16);
    unsigned char *stk = (unsigned char *)mi_malloc_aligned(OS_IST_FAULT + OS_IST_IRQ + OS_IST_NMI, 16);
    if (!g || !tss || !stk || n > 0x10000) {
        mi_free(g);
        mi_free(tss);
        mi_free(stk);
        return 0;
    }
    memcpy(g, (const void *)os_bsp_gdtr.base, (size_t)os_bsp_gdtr.limit + 1);
    struct os_tss64 *t = (struct os_tss64 *)tss;
    t->ist[0]          = (uint64_t)(uintptr_t)(stk + OS_IST_FAULT);
    t->ist[1]          = (uint64_t)(uintptr_t)(stk + OS_IST_FAULT + OS_IST_IRQ);
    t->ist[2]          = (uint64_t)(uintptr_t)(stk + OS_IST_FAULT + OS_IST_IRQ + OS_IST_NMI);
    t->iomap           = sizeof *t;
    uint64_t b = (uint64_t)(uintptr_t)tss, lim = sizeof *t - 1, *d = (uint64_t *)(g + old);
    /* 64-bit available TSS, present */
    d[0] = (lim & 0xFFFF) | (b & 0xFFFFFF) << 16 | (uint64_t)0x89 << 40 | ((lim >> 16) & 0xF) << 48 | ((b >> 24) & 0xFF) << 56;
    d[1] = b >> 32;
    c->tss_sel = (uint16_t)old;
#else
    size_t         n = old;
    unsigned char *g = (unsigned char *)mi_malloc_aligned(n, 16);
    if (!g) {
        return 0;
    }
    memcpy(g, (const void *)os_bsp_gdtr.base, (size_t)os_bsp_gdtr.limit + 1);
#endif
    c->gdt       = g;
    c->gdt_limit = (uint16_t)(n - 1);
    return 1;
}

/* Loads core `c`'s GDT, TSS and the shared IDT, with CS and the data
 * segments reloaded to the boot core's selectors (FS and GS stay: on
 * x86_64 their bases are the thread register). */
#if !defined(OS_CODE16)
static void os_core_load_tables(struct os_core *c) {
    struct os_xdtr g = {c->gdt_limit, (uintptr_t)c->gdt};
    struct os_xdtr i = {256 * (sizeof(uintptr_t) == 8 ? 16 : 8) - 1, (uintptr_t)os_own_idt};
    __asm__ volatile("lgdt %0" ::"m"(g) : "memory");
#if defined(__x86_64__)
    uintptr_t cs = os_bsp_cs, scratch;
    __asm__ volatile("pushq %1\n  leaq 1f(%%rip), %0\n  pushq %0\n  lretq\n1:" : "=&r"(scratch) : "r"(cs) : "memory");
#else
    uintptr_t cs = os_bsp_cs;
    __asm__ volatile("pushl %0\n  pushl $1f\n  lret\n1:" ::"r"(cs) : "memory");
#endif
    __asm__ volatile("mov %0, %%ss\n  mov %1, %%ds\n  mov %1, %%es" ::"r"((uintptr_t)os_bsp_ss), "r"((uintptr_t)os_bsp_ds) : "memory");
#if defined(__x86_64__)
    /* busy from an earlier load (a core lent, then started again) */
    c->gdt[c->tss_sel + 5] &= (unsigned char)~2u;
    __asm__ volatile("ltr %0" ::"r"(c->tss_sel) : "memory");
#endif
    __asm__ volatile("lidt %0" ::"m"(i) : "memory");
}
#endif

/* x86_rt.c's IDT filled for the cores the scheduler owns: the fault stubs
 * on IST 1, the scheduler's interrupts and every stray vector the 8259s or
 * the APIC may raise on IST 2, NMI on IST 3. */
#if !defined(OS_CODE16)
static void os_own_idt_build(void) {
    os_own_idt = os_x86_own_idt();
    for (unsigned int v = 0x20; v < 0x30; ++v) {
        os_x86_own_gate(v, os_irq_spurious, 2);
    }
    os_x86_own_gate(0xFF, os_irq_spurious, 2);
    os_x86_own_gate(OS_VEC_PIT, os_irq_0x20, 2);
    os_x86_own_gate(OS_VEC_TICK, os_irq_0x40, 2);
    os_x86_own_gate(OS_VEC_RESCHED, os_irq_0x41, 2);
    os_x86_own_gate(OS_VEC_STOP, os_irq_0x42, 2);
    os_x86_own_gate(2, os_irq_nmi, 3);
}
#endif

/* What core `c` needs before it runs a thread, the same on every core:
 * CR0 with the FPU on and no trap on it, CR4 (and on a core the scheduler
 * started itself, CR3) as the boot core's, XCR0 as the boot core's, its
 * tables, its idle thread's thread register, its local APIC and timer. 0
 * when the core's vector state cannot match the boot core's: the core is
 * never used, rather than every thread losing state to a smaller save
 * area. `own`: started by INIT-SIPI, not lent by firmware, which keeps its
 * own CR3 and CR4 bits. */
static int os_core_install(struct os_core *c, int own) {
    if (os_vec_kind == OS_VEC_XSAVE) {
        /* XSAVE and every XCR0 bit the boot core set, checked before CR4
         * and XSETBV: either faults on a core that lacks one, and the
         * trampoline's IDT catches nothing */
        uint32_t r[4];
        os_cpuid(1, 0, r);
        if (!(r[2] & (1u << 26))) {
            return 0;
        }
        os_cpuid(0xD, 0, r);
        if ((r[0] & os_xcr0_lo) != os_xcr0_lo || (r[3] & os_xcr0_hi) != os_xcr0_hi) {
            return 0;
        }
    }
    os_wr_cr0((os_rd_cr0() | 0x22u) & ~(uintptr_t)0xC); /* MP, NE on; EM, TS off */
    uintptr_t cr4 = os_rd_cr4();
    if (own) {
        /* VMXE, SMXE, PCIDE and CET stay off: the core never runs a
         * hypervisor, its CR3 has no PCID, and its stacks no shadow */
        cr4 = os_bsp_cr4 & ~(uintptr_t)((1u << 13) | (1u << 14) | (1u << 17) | (1u << 23));
    } else {
        cr4 |= os_bsp_cr4 & (uintptr_t)((1u << 9) | (1u << 10) | (1u << 18));
    }
    os_wr_cr4(cr4);
#if defined(__x86_64__)
    if (own) {
        os_wr_cr3(os_bsp_cr3);
    }
#endif

    if (os_vec_kind == OS_VEC_XSAVE) {
        uint32_t r[4];
        __asm__ volatile("xsetbv" ::"c"(0), "a"(os_xcr0_lo), "d"(os_xcr0_hi) : "memory");
        os_cpuid(0xD, 0, r);
        if (r[1] != os_vec_size) {
            return 0;
        }
    }
#if !defined(OS_CODE16)
    os_core_load_tables(c); /* real mode: the IVT at 0, the same on every core */
#endif
    c->current = c->idle;
    os_tls_set(c->idle->tp);
    os_lapic_on(c);
    return 1;
}

/* --- x86: finding and starting the cores --------------------------------- */

/* An x86_64 core goes through the same long-mode stage as the boot code of
 * a Multiboot image (x86_long.h); its 64-bit half is os_ap_long. */
#if defined(__x86_64__)
#include "x86_long.h"
__asm__(".text\n" OS_X86_LONG_STAGE("os_ap_stage") ".code64\n"
        ".globl os_ap_long\nos_ap_long:\n"
        "  movl $0x10, %eax\n  movl %eax, %ds\n  movl %eax, %es\n  movl %eax, %ss\n"
        "  movl %esp, %esp\n  andq $-16, %rsp\n  movl %ebx, %edi\n  movl %ebx, %ecx\n"
        "  subq $32, %rsp\n  call os_ap_main\n  ud2\n");
void os_ap_stage(void);
void os_ap_long(void);
#endif

/* The trampoline: copied to page A below 1 MiB, where INIT-SIPI-SIPI
 * starts a core in real mode at A:0. It loads a GDT of its own (null,
 * 32-bit code 0x08, data 0x10, 64-bit code 0x18) and an IDT of limit 0, so
 * any fault resets the core rather than running stray code, enters
 * protected mode, takes a slot with `lock xadd` (every core may run the
 * page at once) and that slot's stack, then on x86_64 enters long mode
 * through the stage and calls os_ap_main(slot); on i686 it turns SSE on,
 * paging on as the boot core has it, and calls os_ap_main(slot). The data
 * block after the code is patched when the page is filled. */
#if defined(OS_CODE16)
/* 16-bit code's trampoline: the core stays in real mode. It takes a slot
 * and that slot's stack (below 64 KiB), sets DS = ES = SS = 0 and jumps far
 * into the image's code segment, where os_ap16_entry sets unreal mode on
 * this core (its segment caches are its own) and calls os_ap_main(slot). */
__asm__(".section .text.os_ap16,\"ax\",@progbits\n.p2align 4\n"
        "os_ap16_blob:\n"
        "  cli\n  cld\n"
        "  movl $1, %eax\n  lock xaddl %eax, %cs:(os_ap16_next - os_ap16_blob)\n"
        "  movl %cs:(os_ap16_stacks - os_ap16_blob)(,%eax,4), %esp\n"
        "  movl %eax, %ebx\n"
        "  xorw %ax, %ax\n  movw %ax, %ds\n  movw %ax, %es\n  movw %ax, %ss\n  movw %ax, %fs\n  movw %ax, %gs\n"
        "  ljmpw *%cs:(os_ap16_far - os_ap16_blob)\n"
        ".p2align 2\n"
        "os_ap16_far:\n  .word 0, 0\n"
        "os_ap16_next:\n  .long 0\n"
        "os_ap16_stacks:\n"
        "os_ap16_entry:\n"
        "  callw __kairo_unreal\n"
        "  andl $-16, %esp\n  subl $12, %esp\n  pushl %ebx\n  calll os_ap_main\n"
        "1:\n  cli\n  hlt\n  jmp 1b\n");
extern unsigned char os_ap16_blob[], os_ap16_far[], os_ap16_next[], os_ap16_stacks[];
void                 os_ap16_entry(void);
#define OS_AP16_OFF(p) ((uintptr_t)(p) - (uintptr_t)os_ap16_blob)
#define OS_AP_STACKS   OS_AP16_OFF(os_ap16_stacks)
#else
#define OS_APS(x) OS_SYM(os_apd_##x)
#define OS_APO(x) "(" OS_APS(x) " - " OS_SYM(os_ap_blob) ")"
__asm__(".text\n.p2align 4\n"
        ".globl " OS_SYM(os_ap_blob) "\n" OS_SYM(os_ap_blob) ":\n"
        ".code16\n"
        "  cli\n  cld\n"
        "  xorl %ebp, %ebp\n  movw %cs, %bp\n  shll $4, %ebp\n"
        "  movw %cs, %ax\n  movw %ax, %ds\n"
        "  lidtl " OS_APO(idt) "\n"
        "  lgdtl " OS_APO(gdtr) "\n"
        "  movl %cr0, %eax\n  orl $1, %eax\n  movl %eax, %cr0\n"
        "  ljmpl *" OS_APO(far) "\n"
        ".code32\n"
        ".globl " OS_APS(pm32) "\n" OS_APS(pm32) ":\n"
        "  movl $0x10, %eax\n  movw %ax, %ds\n  movw %ax, %es\n  movw %ax, %ss\n  movw %ax, %fs\n  movw %ax, %gs\n"
        "  movl $1, %eax\n  lock xaddl %eax, " OS_APO(next) "(%ebp)\n"
        "  movl " OS_APO(stacks) "(%ebp,%eax,4), %esp\n"
        "  movl %eax, %ebx\n"
#if defined(__x86_64__)
        "  movl " OS_APO(cr3) "(%ebp), %edi\n"
        "  movl " OS_APO(target) "(%ebp), %esi\n"
        "  movl $0x18, %edx\n"
        "  movl " OS_APO(la57) "(%ebp), %ecx\n"
        "  jmp *" OS_APO(entry) "(%ebp)\n"
#else
        "  movl %cr0, %eax\n  andl $0xFFFFFFF3, %eax\n  orl $0x22, %eax\n  movl %eax, %cr0\n"
        "  movl %cr4, %eax\n  orl $0x600, %eax\n  movl %eax, %cr4\n"
        "  movl " OS_APO(cr0) "(%ebp), %eax\n  testl $0x80000000, %eax\n  jz 1f\n"
        "  movl " OS_APO(cr4) "(%ebp), %ecx\n  orl $0x600, %ecx\n  movl %ecx, %cr4\n"
        "  movl " OS_APO(cr3) "(%ebp), %ecx\n  movl %ecx, %cr3\n"
        "  andl $0xFFFFFFF3, %eax\n  orl $0x22, %eax\n  movl %eax, %cr0\n"
        "1:\n"
        "  andl $-16, %esp\n  subl $12, %esp\n  pushl %ebx\n"
        "  call *" OS_APO(entry) "(%ebp)\n"
        "2:\n  cli\n  hlt\n  jmp 2b\n"
#endif
        ".p2align 3\n"
        ".globl " OS_APS(gdtr) "\n" OS_APS(gdtr) ":\n  .word 31\n  .long 0\n"
        ".p2align 2\n"
        ".globl " OS_APS(far) "\n" OS_APS(far) ":\n  .long 0\n  .word 0x08\n"
        ".p2align 2\n"
        ".globl " OS_APS(next) "\n" OS_APS(next) ":\n  .long 0\n"
        ".globl " OS_APS(cr3) "\n" OS_APS(cr3) ":\n  .long 0\n"
        ".globl " OS_APS(cr4) "\n" OS_APS(cr4) ":\n  .long 0\n"
        ".globl " OS_APS(cr0) "\n" OS_APS(cr0) ":\n  .long 0\n"
        ".globl " OS_APS(entry) "\n" OS_APS(entry) ":\n  .long 0\n"
        ".globl " OS_APS(target) "\n" OS_APS(target) ":\n  .long 0\n"
        ".globl " OS_APS(la57) "\n" OS_APS(la57) ":\n  .long 0\n"
        ".globl " OS_APS(idt) "\n" OS_APS(idt) ":\n  .word 0\n  .long 0\n"
        ".p2align 3\n"
        ".globl " OS_APS(gdt) "\n" OS_APS(gdt) ":\n"
        "  .quad 0\n  .quad 0x00CF9A000000FFFF\n  .quad 0x00CF92000000FFFF\n  .quad 0x00AF9A000000FFFF\n"
        ".globl " OS_APS(stacks) "\n" OS_APS(stacks) ":\n"
#if defined(__x86_64__)
        ".code64\n"
#endif
        );

extern unsigned char os_ap_blob[], os_apd_pm32[], os_apd_gdtr[], os_apd_far[], os_apd_next[], os_apd_cr3[],
    os_apd_cr4[], os_apd_cr0[], os_apd_entry[], os_apd_target[], os_apd_la57[], os_apd_gdt[], os_apd_stacks[];

#define OS_AP_OFF(p) ((uintptr_t)(p) - (uintptr_t)os_ap_blob)
#define OS_AP_STACKS OS_AP_OFF(os_apd_stacks)
#endif

void os_ap_main(uintptr_t slot);

/* The cores the firmware's tables list besides this one: the MADT's
 * enabled local APIC and x2APIC entries, else the MP table's enabled
 * processors (its default configurations are two cores, ids 0 and 1).
 * Ids are de-duplicated; an entry shorter than 2 bytes or past the table
 * ends the walk. */
static int os_list_add(uint32_t *ids, int n, int max, uint32_t id, uint32_t self) {
    if (id == self || n >= max || !os_apic_reachable(id)) {
        return n;
    }
    for (int i = 0; i < n; ++i) {
        if (ids[i] == id) {
            return n;
        }
    }
    ids[n] = id;
    return n + 1;
}

#if defined(OS_BARE_X86)
static const unsigned char *os_mp_float_in(uintptr_t lo, uintptr_t hi) {
    for (uintptr_t a = lo; a + 16 <= hi; a += 16) {
        const unsigned char *p = (const unsigned char *)a;
        if (!memcmp(p, "_MP_", 4) && os_acpi_sum(p, 16)) {
            return p;
        }
    }
    return 0;
}

static int os_cores_listed(uint32_t *ids, int max, uint32_t self) {
    int                  n = 0;
    const unsigned char *m = os_acpi_table("APIC"), *e;
    if (m) {
        for (uint32_t at = 0; (e = os_madt_next(m, &at));) {
            if (e[0] == 0 && e[1] >= 8 && e[3] != 0xFF && (os_ld32(e + 4) & 1)) {
                n = os_list_add(ids, n, max, e[3], self);
            } else if (e[0] == 9 && e[1] >= 16 && (os_ld32(e + 8) & 1)) {
                n = os_list_add(ids, n, max, os_ld32(e + 4), self);
            }
        }
        return n;
    }
    uintptr_t            ebda = (uintptr_t)(*(volatile uint16_t *)0x40E) << 4;
    uintptr_t            top  = (uintptr_t)(*(volatile uint16_t *)0x413) * 1024;
    const unsigned char *fp   = ebda >= 0x80000 && ebda < 0xA0000 ? os_mp_float_in(ebda, ebda + 1024) : 0;
    if (!fp && top >= 1024 && top <= 0xA0000) {
        fp = os_mp_float_in(top - 1024, top);
    }
    if (!fp) {
        fp = os_mp_float_in(0xF0000, 0x100000);
    }
    if (!fp) {
        return 0;
    }
    if (fp[11] != 0) {
        n = os_list_add(ids, n, max, 0, self);
        return os_list_add(ids, n, max, 1, self);
    }
    const unsigned char *t = (const unsigned char *)(uintptr_t)os_ld32(fp + 4);
    if (!t || memcmp(t, "PCMP", 4)) {
        return 0;
    }
    uint32_t count = (uint32_t)t[34] | (uint32_t)t[35] << 8, len = (uint32_t)t[4] | (uint32_t)t[5] << 8;
    uint32_t at    = 44;
    for (uint32_t i = 0; i < count && at < len; ++i) {
        if (t[at] == 0) {
            if (t[at + 3] & 1) {
                n = os_list_add(ids, n, max, t[at + 1], self);
            }
            at += 20;
        } else {
            at += 8;
        }
    }
    return n;
}
#endif

/* Starts every listed core in state OFFLINE or FIRMWARE by INIT, 10 ms,
 * SIPI, 200 us, SIPI, 200 us, all at once, through the trampoline
 * at page `a`. With no firmware its 4096 bytes are copied aside first and
 * put back once every core is ONLINE or, after 100 ms more, FAILED; a
 * FAILED core gets INIT first, so one that answers late waits for a SIPI
 * instead of running whatever the page holds then. Under UEFI the page is
 * the scheduler's own (EfiLoaderData) and stays as it is: a late core
 * finds no record to start and halts. An x86_64 core needs
 * the boot core's page table below 4 GiB and the image there too (32-bit
 * code loads CR3 and jumps to the stage), which a machine without an OS
 * and UEFI's one-to-one map give; elsewhere no core is started. */
static void os_start_aps(uintptr_t a) {
    if (!os_have_lapic || a < 0x1000 || a > 0x9E000 || (a & 0xFFF)) {
        return;
    }
    uint32_t  m = 0;
    uintptr_t cap = (4096 - OS_AP_STACKS) / 4;
    for (uint32_t i = 1; i < os_ncores; ++i) {
        uint32_t s = os_cores[i].state;
        if ((s == OS_CORE_OFFLINE || s == OS_CORE_FIRMWARE) && (uint64_t)(uintptr_t)os_cores[i].boot_top <= 0xFFFFFFFFu) {
            ++m;
        }
    }
    if (!m || m > cap) {
        return;
    }
#if defined(__x86_64__)
    if (os_bsp_cr3 > 0xFFFFFFFFu || (uintptr_t)os_ap_stage > 0xFFFFFFFFu || (uintptr_t)os_ap_long > 0xFFFFFFFFu) {
        return;
    }
#endif
    unsigned char *p = (unsigned char *)a;
#if defined(OS_CODE16)
    /* the blob is code: its bytes are at the code segment's base plus its
     * offset, not at the offset as data */
    memcpy(p, (const void *)(((uintptr_t)os_cs16() << 4) + (uintptr_t)os_ap16_blob), OS_AP_STACKS);
    *(uint16_t *)(p + OS_AP16_OFF(os_ap16_far))     = (uint16_t)(uintptr_t)os_ap16_entry;
    *(uint16_t *)(p + OS_AP16_OFF(os_ap16_far) + 2) = os_cs16();
    *(uint32_t *)(p + OS_AP16_OFF(os_ap16_next))    = 0;
#else
#if defined(OS_BARE_X86)
    static unsigned char saved[4096];
    memcpy(saved, p, 4096);
#endif
    memcpy(p, os_ap_blob, OS_AP_OFF(os_apd_stacks));
    *(uint32_t *)(p + OS_AP_OFF(os_apd_gdtr) + 2) = (uint32_t)(a + OS_AP_OFF(os_apd_gdt));
    *(uint32_t *)(p + OS_AP_OFF(os_apd_far))      = (uint32_t)(a + OS_AP_OFF(os_apd_pm32));
    *(uint32_t *)(p + OS_AP_OFF(os_apd_next))     = 0;
    *(uint32_t *)(p + OS_AP_OFF(os_apd_cr0))      = (uint32_t)os_bsp_cr0;
    *(uint32_t *)(p + OS_AP_OFF(os_apd_cr4))      = (uint32_t)os_bsp_cr4;
#if defined(__x86_64__)
    *(uint32_t *)(p + OS_AP_OFF(os_apd_cr3))    = (uint32_t)(os_bsp_cr3 & ~(uintptr_t)0xFFF);
    *(uint32_t *)(p + OS_AP_OFF(os_apd_entry))  = (uint32_t)(uintptr_t)os_ap_stage;
    *(uint32_t *)(p + OS_AP_OFF(os_apd_target)) = (uint32_t)(uintptr_t)os_ap_long;
    *(uint32_t *)(p + OS_AP_OFF(os_apd_la57))   = (os_bsp_cr4 & (1u << 12)) ? 1 : 0;
#else
    *(uint32_t *)(p + OS_AP_OFF(os_apd_cr3))   = (uint32_t)os_bsp_cr3;
    *(uint32_t *)(p + OS_AP_OFF(os_apd_entry)) = (uint32_t)(uintptr_t)os_ap_main;
#endif
#endif
    uint32_t *stacks = (uint32_t *)(p + OS_AP_STACKS);
    uint32_t  k      = 0;
    for (uint32_t i = 1; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        if ((c->state == OS_CORE_OFFLINE || c->state == OS_CORE_FIRMWARE) && (uint64_t)(uintptr_t)c->boot_top <= 0xFFFFFFFFu) {
            stacks[k++] = (uint32_t)(uintptr_t)c->boot_top;
            __atomic_store_n(&c->state, OS_CORE_STARTING, __ATOMIC_RELEASE);
        }
    }
    for (uint32_t i = 1; i < os_ncores; ++i) {
        if (os_cores[i].state == OS_CORE_STARTING) {
            os_ipi(os_cores[i].hwid, 0x4500); /* INIT */
        }
    }
    os_delay_us(10000);
    for (int round = 0; round < 2; ++round) {
        for (uint32_t i = 1; i < os_ncores; ++i) {
            if (os_cores[i].state == OS_CORE_STARTING) {
                os_ipi(os_cores[i].hwid, 0x4600 | (uint32_t)(a >> 12)); /* SIPI */
            }
        }
        os_delay_us(200);
    }
    uint64_t t0 = os_counter(), span = os_hz / 10;
    for (uint32_t i = 1; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        while (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_STARTING && os_counter() - t0 < span) {
            os_pause();
        }
        uint32_t want = OS_CORE_STARTING;
        if (__atomic_compare_exchange_n(&c->state, &want, OS_CORE_FAILED, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
#if defined(OS_BARE_X86)
            os_ipi(c->hwid, 0x4500); /* INIT: back to waiting for a SIPI */
#endif
        }
    }
#if defined(OS_BARE_X86) && !defined(OS_CODE16)
    memcpy(p, saved, 4096);
#endif
}

/* A core's first code after the trampoline, on its boot stack: find its
 * record by APIC id, set it up, go online and run its idle thread. A core
 * that finds no record in state STARTING (late, or not asked for) halts
 * for good on that stack, which is never freed. */
__attribute__((used, noreturn)) void os_ap_main(uintptr_t slot) {
    (void)slot;
    if (os_x2apic) {
        /* xAPIC first: disabled to x2APIC in one write faults */
        uint64_t b = os_rdmsr(0x1B);
        if ((b & 0xC00) != 0xC00) {
            os_wrmsr(0x1B, b | 0x800);
            os_wrmsr(0x1B, b | 0xC00);
        }
    }
    uint32_t        id = os_lapic_id();
    struct os_core *c  = 0;
    for (uint32_t i = 1; i < __atomic_load_n(&os_ncores, __ATOMIC_ACQUIRE); ++i) {
        if (os_cores[i].hwid == id) {
            c = &os_cores[i];
        }
    }
    if (!c || __atomic_load_n(&c->state, __ATOMIC_ACQUIRE) != OS_CORE_STARTING || !os_core_install(c, 1)) {
        if (c) {
            uint32_t want = OS_CORE_STARTING;
            __atomic_compare_exchange_n(&c->state, &want, OS_CORE_FAILED, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
        }
        os_halt();
    }
    uint32_t want = OS_CORE_STARTING;
    if (!__atomic_compare_exchange_n(&c->state, &want, OS_CORE_ONLINE, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        os_halt();
    }
    void *dropped;
    os_ctx_switch(&dropped, c->idle->sp);
    __builtin_unreachable();
}

/* The boot core takes the tables and interrupts it owns: the 8259s moved
 * and masked, x86_rt.c's IDT, a GDT copy with a TSS of its own, and its
 * local APIC timer, or with no local APIC that counts PIT channel 0 at
 * 1 kHz on IRQ 0 where an 8254 counts; else no tick at all, threads switch
 * when they block or yield and the idle thread polls the deadlines.
 * Interrupts off; the caller turns them on. */
static int os_bsp_own(void) {
    struct os_core *c = OS_BSP;
#if defined(OS_CODE16)
    /* the BIOS's 8259s and vectors stay; its timer is the tick, and the
     * local APIC takes only the other cores' wake-ups and stops */
    os_ivt_hook();
    if (os_have_lapic) {
        os_lapic_on(c);
        os_lapic_write(0x320, 1u << 16);
    }
    c->ticks = 1;
    return 1;
#else
    os_pic_quiet();
    os_own_idt_build();
#if defined(__x86_64__)
    if (!c->gdt && !os_core_tables(c)) {
        return 0;
    }
#else
    c->gdt       = (unsigned char *)os_bsp_gdtr.base;
    c->gdt_limit = os_bsp_gdtr.limit;
#endif
    os_core_load_tables(c);
    if (os_have_lapic) {
        os_lapic_on(c);
        if (c->ticks) {
            return 1;
        }
    }
    if (!os_x86_hz_pit()) {
        os_no_tick = 1;
        return 1;
    }
    os_outb(0x43, 0x34);
    os_outb(0x40, (uint8_t)1193);
    os_outb(0x40, (uint8_t)(1193 >> 8));
    os_outb(0x21, 0xFE);
    c->ticks = 1;
    return 1;
#endif
}

static void os_timer_stop(void) {
    if (os_have_lapic) {
        os_lapic_write(0x320, 1u << 16);
    }
#if defined(OS_CODE16)
    /* the BIOS runs on after the program: its vectors and its local APIC as
     * they were, on the boot core (os_thread_shutdown moves there) */
    if (os_ivt_hooked) {
        for (int i = 0; i < 6; ++i) {
            *(volatile uint32_t *)(uintptr_t)(os_ivt_vecs[i] * 4u) = os_ivt_was[i];
        }
    }
    os_apic16_restore();
#else
    os_outb(0x21, 0xFF);
#endif
}

#if defined(OS_BARE_X86)
/* Bring-up on a machine with no firmware left: the cores the tables list,
 * the boot core's own tables and timer, then the others by INIT-SIPI. The
 * trampoline page is 0x8000, or 0x70000 where the image covers 0x8000. */
extern char _end[] __attribute__((weak));
static void os_smp_bare_start(void) {
    os_bsp_snapshot();
    int lapic = os_lapic_mode();
#if defined(OS_CODE16)
    lapic = lapic && os_x2apic_on();
#endif
    if (lapic) {
        uint32_t ids[OS_MAX_CORES];
        int      n = os_cores_listed(ids, OS_MAX_CORES - 1, os_lapic_id());
        OS_BSP->hwid = os_lapic_id();
        for (int i = 0; i < n; ++i) {
            if (!os_core_new(ids[i])) {
                break;
            }
        }
    }
    os_bsp_own();
    if (os_ncores > 1) {
#if defined(OS_CODE16)
        /* the page legacy_start.cc keeps out of the heap */
        os_start_aps(os_ap16_page);
#else
        uintptr_t img = (uintptr_t)os_ap_blob, a = 0x8000;
        if (img < 0x9000 && (uintptr_t)_end > 0x8000) {
            a = 0x70000;
        }
        os_start_aps(a);
#endif
    }
}
#endif

/* --- UEFI before ExitBootServices: lent cores and the boot core's gates --- */

#if defined(OS_UEFI_X86)

static void os_fw_save(struct os_core *c) {
    struct os_xdtr g, i;
    __asm__ volatile("sgdt %0" : "=m"(g));
    __asm__ volatile("sidt %0" : "=m"(i));
    __asm__ volatile("str %0" : "=r"(c->fw.tr));
    c->fw.gdt_limit = g.limit;
    c->fw.gdt_base  = g.base;
    c->fw.idt_limit = i.limit;
    c->fw.idt_base  = i.base;
    c->fw.cr0       = os_rd_cr0();
    c->fw.cr4       = os_rd_cr4();
    if (c->fw.cr4 & (1u << 18)) {
        uint32_t lo, hi;
        __asm__ volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
        c->fw.xcr0 = lo | (uint64_t)hi << 32;
    }
#if defined(__x86_64__)
    c->fw.tls_base = os_rdmsr(0xC0000101);
#endif
    c->fw.svr  = os_lapic_read(0xF0);
    c->fw.lvt  = os_lapic_read(0x320);
    c->fw.div  = os_lapic_read(0x3E0);
    c->fw.tpr  = os_lapic_read(0x80);
    c->fw.init = os_lapic_read(0x380);
}

/* Exactly what os_fw_save found: the firmware saves the
 * core's registers after the procedure returns and loads them at its next
 * start. A task register the firmware had goes back with its descriptor's
 * busy bit cleared, as the firmware does itself; one it did not have stays
 * this core's, above the firmware GDT's limit, which the firmware skips. */
static void os_fw_restore(struct os_core *c) {
    os_lapic_write(0x320, 1u << 16);
    os_lapic_write(0x3E0, c->fw.div);
    os_lapic_write(0x380, c->fw.init);
    os_lapic_write(0x320, c->fw.lvt);
    os_lapic_write(0x80, c->fw.tpr);
    os_lapic_write(0xF0, c->fw.svr);
    if ((c->fw.cr4 & (1u << 18)) && (os_rd_cr4() & (1u << 18))) {
        __asm__ volatile("xsetbv" ::"c"(0), "a"((uint32_t)c->fw.xcr0), "d"((uint32_t)(c->fw.xcr0 >> 32)) : "memory");
    }
    os_wr_cr4(c->fw.cr4);
    os_wr_cr0(c->fw.cr0);
    struct os_xdtr g = {c->fw.gdt_limit, c->fw.gdt_base}, i = {c->fw.idt_limit, c->fw.idt_base};
    __asm__ volatile("lgdt %0" ::"m"(g) : "memory");
    __asm__ volatile("lidt %0" ::"m"(i) : "memory");
    if (c->fw.tr && (size_t)c->fw.tr + 8 <= (size_t)c->fw.gdt_limit + 1) {
        ((unsigned char *)c->fw.gdt_base)[c->fw.tr + 5] &= (unsigned char)~2u;
        __asm__ volatile("ltr %0" ::"r"(c->fw.tr) : "memory");
    }
#if defined(__x86_64__)
    os_wrmsr(0xC0000101, c->fw.tls_base);
#endif
}

/* The procedure MP Services runs on a lent core: keep what the
 * firmware set, install the scheduler's state, run the idle thread until
 * the core is asked back, then put everything back and return. */
static void os_core_loop(void *arg) {
    struct os_core *c = (struct os_core *)arg;
    uintptr_t       f = os_irq_save();
    os_fw_save(c);
    if (!os_core_install(c, 0)) {
        os_fw_restore(c);
        __atomic_store_n(&c->state, OS_CORE_FAILED, __ATOMIC_RELEASE);
        os_irq_restore(f);
        return;
    }
    os_vec_save(c->fw_vec);
    __atomic_store_n(&c->state, OS_CORE_ONLINE, __ATOMIC_RELEASE);
    os_ctx_switch(&c->fw_sp, c->idle->sp);
    /* asked back, stopped (os_core_stop, or an NMI through os_nmi_leave),
     * or a crash's owner handed on: its context is saved, so the boot core
     * may run it now */
    struct os_thr *h = c->handoff;
    if (h) {
        c->handoff = 0;
        __atomic_store_n(&os_crash_moving, h, __ATOMIC_RELEASE);
        os_ipi(OS_BSP->hwid, OS_VEC_STOP);
    }
    os_vec_restore(c->fw_vec);
    os_fw_restore(c);
    __atomic_store_n(&c->state, OS_CORE_FIRMWARE, __ATOMIC_RELEASE);
    os_irq_restore(f);
}

/* Lends core `c` to the scheduler; on failure it stays the firmware's
 * until ExitBootServices, and the program runs on the others. */
static void os_fw_lend(struct os_core *c) {
    __atomic_store_n(&c->state, OS_CORE_STARTING, __ATOMIC_RELEASE);
    if (!os_uefi_mp_start(c->mp_number, os_core_loop, c, &c->event)) {
        c->event = 0;
        __atomic_store_n(&c->state, OS_CORE_FIRMWARE, __ATOMIC_RELEASE);
    }
}

/* Every lent core back to the firmware, then the firmware's view of each
 * procedure as ended (its 100 ms poll signals the event), at most 1 s. */
static void os_fw_take_back(void) {
    uintptr_t f = os_irq_save(); /* an xAPIC's ICR is two writes */
    for (uint32_t i = 1; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        if (c->fw_sp || c->state == OS_CORE_STARTING) {
            c->recall = 1;
            os_send_resched(c);
        }
    }
    uint64_t t0 = os_counter();
    for (uint32_t i = 1; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        while (c->event && os_counter() - t0 < os_hz) {
            uint32_t s = __atomic_load_n(&c->state, __ATOMIC_ACQUIRE);
            if (s == OS_CORE_FIRMWARE || s == OS_CORE_FAILED) {
                break;
            }
            if (s == OS_CORE_ONLINE) {
                os_send_resched(c);
            }
            os_delay_us(100);
        }
    }
    os_irq_restore(1); /* the firmware's poll is a timer event */
    for (uint32_t i = 1; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        if (c->event) {
            for (int ms = 0; ms < 1000 && !os_uefi_event_done(c->event); ++ms) {
            }
            os_uefi_event_close(c->event);
            c->event = 0;
        }
        c->recall = 0;
    }
    if (!f) {
        os_irq_save();
    }
}

/* The boot core is preempted under boot services through the firmware's
 * own interrupts: every present gate 0x20 to 0xFF of its IDT but the
 * scheduler's own points at a thunk that runs the firmware's handler
 * through a made-up interrupt frame and then the scheduler's tail
 * (os_fw_tail). The firmware's gates are kept whole and put back before the
 * image returns. x86_64 only: i686 UEFI's boot core switches when its
 * thread calls the scheduler. */
static uint64_t os_fw_gates[224][2];
static int      os_fw_wrapped;
#if defined(__x86_64__)
uint64_t os_fw_old[256] __attribute__((used));
__asm__(".text\n.p2align 4\n"
        ".globl os_fw_thunks\nos_fw_thunks:\n"
        ".set os_fw_v, 0x20\n"
        ".rept 224\n"
        "  .p2align 4\n"
        "  .byte 0x68\n  .long os_fw_v\n"
        "  jmp os_fw_thunk_common\n"
        "  .set os_fw_v, os_fw_v + 1\n"
        ".endr\n"
        "os_fw_thunk_common:\n"
        "  pushq %rcx\n  pushq %rax\n"
        "  movq %rsp, %rax\n  andq $-16, %rsp\n"
        "  movl %ss, %ecx\n  pushq %rcx\n  pushq %rax\n  pushfq\n"
        "  movl %cs, %ecx\n  pushq %rcx\n  leaq 1f(%rip), %rcx\n  pushq %rcx\n"
        "  movq 16(%rax), %rcx\n  leaq os_fw_old(%rip), %rax\n  movq (%rax,%rcx,8), %rax\n"
        "  jmpq *%rax\n"
        "1:\n  popq %rax\n  popq %rcx\n  orq $0x100, (%rsp)\n  jmp os_irq_common\n");
extern unsigned char os_fw_thunks[];
extern unsigned char __ImageBase[];
static uintptr_t     os_image_size;
#endif

static void os_fw_wrap(void) {
    struct os_xdtr i;
    __asm__ volatile("sidt %0" : "=m"(i));
    if ((size_t)i.limit + 1 < 256 * 2 * sizeof(uintptr_t)) {
        return;
    }
    uint64_t *idt = (uint64_t *)i.base;
    for (unsigned int v = 0x20; v < 0x100; ++v) {
        os_fw_gates[v - 0x20][0] = idt[(sizeof(uintptr_t) / 4) * v];
        os_fw_gates[v - 0x20][1] = sizeof(uintptr_t) == 8 ? idt[2 * v + 1] : 0;
    }
    os_fw_wrapped = 1;
    os_x86_irq_gate(OS_VEC_RESCHED, os_irq_0x41);
    os_x86_irq_gate(OS_VEC_STOP, os_irq_0x42);
#if defined(__x86_64__)
    const unsigned char *dos = __ImageBase;
    uint32_t             pe  = *(const uint32_t *)(dos + 0x3C);
    os_image_size            = *(const uint32_t *)(dos + pe + 24 + 56);
    for (unsigned int v = 0x20; v < 0x100; ++v) {
        unsigned char *g = (unsigned char *)&idt[2 * v];
        if (v == OS_VEC_RESCHED || v == OS_VEC_STOP || !(g[5] & 0x80)) {
            continue;
        }
        uint64_t old = (uint64_t)(g[0] | g[1] << 8) | (uint64_t)(g[6] | g[7] << 8) << 16 | (uint64_t)(*(uint32_t *)(g + 8)) << 32;
        os_fw_old[v] = old;
        uint64_t t   = (uint64_t)(uintptr_t)(os_fw_thunks + (v - 0x20) * 16);
        g[0]         = (unsigned char)t;
        g[1]         = (unsigned char)(t >> 8);
        g[6]         = (unsigned char)(t >> 16);
        g[7]         = (unsigned char)(t >> 24);
        *(uint32_t *)(g + 8) = (uint32_t)(t >> 32);
    }
#endif
}

static void os_fw_unwrap(void) {
    if (!os_fw_wrapped) {
        return;
    }
    os_fw_wrapped = 0;
    struct os_xdtr i;
    __asm__ volatile("sidt %0" : "=m"(i));
    uint64_t *idt = (uint64_t *)i.base;
    for (unsigned int v = 0x20; v < 0x100; ++v) {
        idt[(sizeof(uintptr_t) / 4) * v] = os_fw_gates[v - 0x20][0];
        if (sizeof(uintptr_t) == 8) {
            idt[2 * v + 1] = os_fw_gates[v - 0x20][1];
        }
    }
}

/* On the boot core, after a crash's stop: waits up to 100 ms for every
 * lent core to be back with the firmware (or never lent), then puts the
 * firmware's interrupt gates back, so the report and the image's Exit run
 * on the firmware's own machine. Interrupts off. */
static void os_fw_quiesce(void) {
    uint64_t t0 = os_counter();
    for (uint32_t i = 1; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        for (;;) {
            uint32_t s = __atomic_load_n(&c->state, __ATOMIC_ACQUIRE);
            if ((s != OS_CORE_ONLINE && s != OS_CORE_STARTING) || os_counter() - t0 >= os_hz / 10) {
                break;
            }
            os_pause();
        }
    }
    os_fw_unwrap();
}

/* Whether the boot core may take a crash's owner now: one is on its way,
 * the stop vector that announces it was taken (one still pending would
 * reach the firmware's own gate for it once the gates are back), and the
 * firmware is at TPL_APPLICATION, so no event callback's frames lie under
 * the owner's report and Exit. A nested interrupt during the TPL test
 * (RestoreTPL enables interrupts) switches nothing. Interrupts off. */
static int os_crash_due(struct os_core *c) {
    if (!__atomic_load_n(&os_crash_moving, __ATOMIC_ACQUIRE) || !__atomic_load_n(&os_crash_ipi, __ATOMIC_ACQUIRE)) {
        return 0;
    }
    c->in_tail = 1;
    int low    = os_uefi_tpl_low();
    __asm__ volatile("cli" ::: "memory");
    c->in_tail = 0;
    return low;
}

/* The boot core takes a crash's owner a lent core handed on (os_core_loop)
 * and resumes it in os_thread_crash_stop, dropping what the boot core ran:
 * once a crash is under way only its owner runs again. Interrupts off;
 * only once os_crash_due, at a point where this core holds no lock (the
 * scheduler's entry, the idle thread, a safe point of os_fw_tail). */
static void os_crash_take(struct os_core *c) {
    struct os_thr *w = __atomic_exchange_n(&os_crash_moving, (struct os_thr *)0, __ATOMIC_ACQ_REL);
    if (!w) {
        return;
    }
    os_fw_quiesce();
    c->current = w;
    w->core    = c;
    w->state   = OS_RUNNING;
    os_tls_set(w->tp);
    void *dropped;
    os_ctx_switch(&dropped, w->sp);
    __builtin_unreachable();
}

/* Whether `pc` is the image's: only x86_64's firmware gates are wrapped. */
static int os_pc_in_image(uintptr_t pc) {
#if defined(__x86_64__)
    return pc - (uintptr_t)__ImageBase < os_image_size;
#else
    (void)pc;
    return 0;
#endif
}

static uint32_t  os_mp_ids[OS_MAX_CORES];
static int       os_mp_n;    /* os_mp_ids listed before ExitBootServices with no scheduler yet */
static uintptr_t os_ap_page; /* the trampoline page, kept from before ExitBootServices */
#if defined(__x86_64__)
static uintptr_t os_pt_page; /* the top-level table's page sys takes at ExitBootServices */
#endif

/* The phase the scheduler owns after ExitBootServices: the firmware's
 * gates put back, the boot core's own tables and timer, every other core
 * by INIT-SIPI from the page taken before the exit. For a scheduler that
 * ran through the exit and one started after it. Interrupts off. */
static void os_own_phase(void) {
    os_fw_unwrap();
#if defined(__x86_64__)
    /* the tables are the program's now: guard pages from here on, for the
     * threads made before the exit too */
    if (os_pt_take((void *)os_pt_page)) {
        os_guard_all();
    }
#endif
    /* no GDT/TSS for the boot core: the others would have none to copy */
    if (os_bsp_own()) {
        os_start_aps(os_ap_page);
    }
}

/* Scheduler start after ExitBootServices: the own phase at once, with the
 * cores MP Services listed before the exit (os_thread_ebs_before); MP
 * Services and the gates are gone. Interrupts off. */
static void os_smp_own_start(void) {
    os_bsp_snapshot();
    if (os_lapic_mode()) {
        OS_BSP->hwid = os_lapic_id();
        for (int i = 0; i < os_mp_n; ++i) {
            if (os_apic_reachable(os_mp_ids[i]) && !os_core_new(os_mp_ids[i])) {
                break;
            }
        }
    }
    os_own_phase();
}

/* Scheduler start under boot services: the IDT the lent cores load, the
 * boot core's wrapped gates, then each usable core MP Services lists, lent
 * one by one (StartupThisAP per core: one that fails costs that core). */
static void os_smp_fw_start(void) {
    os_bsp_snapshot();
    if (!os_lapic_mode()) {
        return;
    }
    OS_BSP->hwid = os_lapic_id();
    os_own_idt_build();
    uintptr_t numbers[OS_MAX_CORES];
    int       n = os_uefi_mp_list(os_mp_ids, numbers, OS_MAX_CORES - 1);
    uintptr_t f = os_irq_save();
    os_fw_wrap();
    os_irq_restore(f);
    for (int i = 0; i < n; ++i) {
        if (!os_apic_reachable(os_mp_ids[i])) {
            continue;
        }
        struct os_core *c = os_core_new(os_mp_ids[i]);
        if (!c) {
            break;
        }
        c->mp_number = numbers[i];
        os_fw_lend(c);
    }
}

#endif /* OS_UEFI_X86 */

/* --- x86: the interrupt dispatch ----------------------------------------------- */

__attribute__((used)) void os_irq(uintptr_t vec, uintptr_t *frame) {
    struct os_core *c = os_this_core();
#if defined(OS_UEFI_X86)
    if (vec >= 0x100) {
        os_fw_tail(c, frame[OS_FRAME_RIP], 0);
        return;
    }
#else
    (void)frame;
#endif
    if (vec == OS_VEC_PIT) {
#if !defined(OS_CODE16)
        os_outb(0x20, 0x20); /* the 8259's end of interrupt; the BIOS's handler sent it in 16-bit code */
#endif
        os_tick(c);
    } else if (vec == OS_VEC_TICK) {
        os_lapic_write(0xB0, 0);
        os_tick(c);
    } else if (vec == OS_VEC_RESCHED || vec == OS_VEC_STOP) {
        os_lapic_write(0xB0, 0);
        if (os_stop_here(c)) {
            os_core_stop(c);
        }
#if defined(OS_UEFI_X86)
        if (c == OS_BSP && !os_uefi_exited) {
            if (vec == OS_VEC_STOP) {
                /* under boot services the boot core's only stop vector is
                 * a lent core's crash hand-off (os_core_loop) */
                __atomic_store_n(&os_crash_ipi, 1, __ATOMIC_RELEASE);
            }
            os_fw_tail(c, frame[OS_FRAME_RIP], 1);
            return;
        }
#endif
        if (c->current != c->idle) {
            os_schedule(1, 0);
        }
    }
}

#elif defined(OS_ARMRV)

/* --- aarch64 and riscv64: the cores, the timer and the interrupts -----------
 *
 *   The scheduler owns these where no firmware is in the way: from its start
 *   on QEMU's virt board, from ExitBootServices under UEFI. Before it, a UEFI
 *   boot core is the firmware's: its timer interrupt goes through
 *   armrv_trap.h's forwarding vectors and comes back to os_trap_fw_tail,
 *   which preempts as x86's wrapped gates do (os_fw_tail); no core is lent
 *   (EDK2's Arm and RISC-V platforms have no MP Services). Once owned:
 *
 *     traps    armrv_trap.h's vectors on every core (virt_rt.c, uefi_rt.c)
 *     timer    1 kHz on every core: the generic timer's virtual timer (PPI
 *              27) through a GICv2 or GICv3 on aarch64, SBI's set_timer on
 *              riscv64
 *     wake-up  SGI 1, or SBI's supervisor software interrupt; the same
 *              interrupt stops a core (os_stop_here)
 *     cores    the firmware's tables: ACPI's MADT and FADT under UEFI on
 *              aarch64, else the device tree's /cpus, /psci and interrupt
 *              controller; started by PSCI CPU_ON (the tables' conduit) or
 *              SBI HSM's hart_start at os_core_entry with a boot record (the
 *              stack, the thread register, the boot core's translation
 *              registers: UEFI's one-to-one map, or none), then os_core_main
 *
 *   Without an interrupt controller the scheduler drives (a GICv1, a program
 *   in machine mode with no SBI) the cores still run threads, switched when
 *   they block or yield, and an idle core polls; without PSCI or HSM there
 *   is the boot core alone. A stop has no NMI here: a core takes the stop's
 *   interrupt whenever its interrupts are on, which is outside every
 *   spinlock; one inside a spinlock section, or spinning to enter one, has
 *   interrupts off for that bounded section and stops at its next look at
 *   the stop (the tick, the scheduler's entry, the idle loop), its locks
 *   released, as the deferred NMI of x86 does. */

#include "armrv.h"
#include "fdt.h"

void       os_trap_install(void);
extern int os_trap_mmode;
#if defined(OS_UEFI)
const void          *os_uefi_fdt(void);
#endif

static const void *os_fdt_tree;               /* the virt board's, from the start code */
static uint64_t    os_boot_hart = UINT64_MAX; /* riscv64: the hart the loader entered on */
static uint32_t    os_own;                    /* the timer and interrupts are the scheduler's */

void os_thread_set_fdt(const void *fdt) { os_fdt_tree = fdt; }
void os_thread_set_boot_hart(uint64_t hart) { os_boot_hart = hart; }

static const void *os_tree(void) {
#if defined(OS_UEFI)
    return os_uefi_fdt();
#else
    return os_fdt_tree;
#endif
}

void os_core_entry(void);

#if defined(__aarch64__)
#if defined(__ELF__)
#define OS_ENTRY_TP "  msr tpidr_el0, x10\n"
#else
#define OS_ENTRY_TP "  mov x18, x10\n"
#endif
/* PSCI enters at the caller's exception level, MMU and caches off,
 * interrupts masked, x0 the context (the boot record, cleaned to memory). */
__asm__(".text\n.balign 4\n.globl os_core_entry\nos_core_entry:\n"
        "  mov x9, x0\n"
        "  mov x10, #0x300000\n  msr cpacr_el1, x10\n  isb\n"
        "  ldr x10, [x9, #40]\n  msr mair_el1, x10\n"
        "  ldr x10, [x9, #32]\n  msr tcr_el1, x10\n"
        "  ldr x10, [x9, #24]\n  msr ttbr0_el1, x10\n"
        "  isb\n  tlbi vmalle1\n  dsb nsh\n  isb\n"
        "  ldr x10, [x9, #48]\n  msr sctlr_el1, x10\n  isb\n"
        "  ldr x10, [x9, #0]\n  mov sp, x10\n"
        "  ldr x10, [x9, #8]\n" OS_ENTRY_TP
        "  ldr x0, [x9, #16]\n  bl os_core_main\n"
        "1:\n  wfi\n  b 1b\n");
#else
/* hart_start enters in supervisor mode, satp 0, interrupts off, a0 the
 * hart, a1 the opaque value (the boot record). */
__asm__(".text\n.balign 4\n.globl os_core_entry\nos_core_entry:\n"
        "  ld t0, 24(a1)\n  csrw satp, t0\n  sfence.vma\n"
        "  ld sp, 0(a1)\n  ld tp, 8(a1)\n"
        ".option push\n.option norelax\n  ld gp, 56(a1)\n.option pop\n"
        "  li t0, 0x2000\n  csrs sstatus, t0\n"
        "  ld a0, 16(a1)\n  call os_core_main\n"
        "1:\n  wfi\n  j 1b\n");
#endif

_Static_assert(offsetof(struct os_boot, ttbr) == 24 && offsetof(struct os_boot, sctlr) == 48
                   && offsetof(struct os_boot, gp) == 56,
               "os_core_entry reads these offsets");

/* --- the interrupt controller and the timer --- */

#if defined(__aarch64__)
/* The distributor; then a GICv2's CPU interface, or a GICv3's
 * redistributor regions (each core's frames are found by affinity) and its
 * system register interface. Null without either. */
static volatile uint32_t *os_gicd, *os_gicc;
static struct {
    uintptr_t base, len;
} os_gicr[4];
static int os_gicr_n, os_gic3;
static int os_has_psci, os_psci_hvc;

#define OS_ICC_SRE     "S3_0_C12_C12_5"
#define OS_ICC_PMR     "S3_0_C4_C6_0"
#define OS_ICC_BPR1    "S3_0_C12_C12_3"
#define OS_ICC_IGRPEN1 "S3_0_C12_C12_7"
#define OS_ICC_IAR1    "S3_0_C12_C12_0"
#define OS_ICC_EOIR1   "S3_0_C12_C12_1"
#define OS_ICC_SGI1R   "S3_0_C12_C11_5"

/* MPIDR's affinity as GICR_TYPER and the SGI register spell it */
static uint32_t os_gic_aff(uint64_t m) { return (uint32_t)((m & 0xFFFFFF) | (m >> 32 & 0xFF) << 24); }

/* The redistributor (RD_base) of the core with affinity m: each one is two
 * 64 KiB frames, four with virtual LPIs (GICR_TYPER bit 1), up to the one
 * marked last (bit 4) or the region's end. */
static volatile uint32_t *os_gicr_of(uint64_t m) {
    uint32_t want = os_gic_aff(m);
    for (int r = 0; r < os_gicr_n; ++r) {
        for (uintptr_t at = os_gicr[r].base; at < os_gicr[r].base + os_gicr[r].len;) {
            volatile uint32_t *rd    = (volatile uint32_t *)at;
            uint32_t           typer = rd[0x8 / 4], aff = rd[0xC / 4];
            if (aff == want) {
                return rd;
            }
            if (typer & 0x10) {
                break;
            }
            at += typer & 2 ? 0x40000 : 0x20000;
        }
    }
    return 0;
}

static void os_gic_bits(volatile uint32_t *banked) {
    banked[0x400 / 4] = 0x80808080u; /* SGIs 0-3 and PPIs 24-27 at one priority */
    banked[0x418 / 4] = 0x80808080u;
    banked[0x100 / 4] = (1u << 1) | (1u << 27); /* SGI 1, the virtual timer */
}

/* This core's SGI 1 and virtual timer on, at one priority, then its CPU
 * interface. GICv2: the distributor's banked registers; the interface's
 * bit (ITARGETSR0 reads back the reader's own). GICv3: its redistributor
 * woken (GICR_WAKER), group 1 in its SGI frame, the system registers. */
static void os_core_irqs(struct os_core *c) {
    if (os_gic3) {
        volatile uint32_t *rd = os_gicr_of(c->hwid);
        if (!rd) {
            return;
        }
        rd[0x14 / 4] &= ~2u;
        while (rd[0x14 / 4] & 4) {
            os_pause();
        }
        volatile uint32_t *sgi = rd + 0x10000 / 4;
        sgi[0x80 / 4]          = ~0u;
        os_gic_bits(sgi);
        uint64_t sre;
        __asm__ volatile("mrs %0, " OS_ICC_SRE : "=r"(sre));
        __asm__ volatile("msr " OS_ICC_SRE ", %0\n  isb" ::"r"(sre | 1));
        __asm__ volatile("msr " OS_ICC_PMR ", %0\n  msr " OS_ICC_BPR1 ", xzr\n  msr " OS_ICC_IGRPEN1 ", %1\n  isb" ::"r"(
                             (uint64_t)0xF0),
                         "r"((uint64_t)1));
    } else if (os_gicc) {
        os_gicd[0x180 / 4] = ~0u;
        os_gic_bits(os_gicd);
        c->gic_if         = os_gicd[0x800 / 4] & 0xFF;
        os_gicc[0x04 / 4] = 0xF0; /* PMR */
        os_gicc[0x08 / 4] = 0;    /* BPR */
        os_gicc[0x00 / 4] = 1;    /* CTLR */
    } else {
        return;
    }
    uint64_t t = os_hz / 1000;
    __asm__ volatile("msr cntv_tval_el0, %0\n  msr cntv_ctl_el0, %1\n  isb" ::"r"(t), "r"((uint64_t)1));
    c->ticks = 1;
}

/* The distributor forwards group 1 with affinity routing (GICv3), or
 * forwards at all (GICv2); a register write on a GICv3 settles when RWP
 * (bit 31) clears. */
static void os_gic_on(void) {
    if (!os_gicd) {
        return;
    }
    os_gicd[0] = 0;
    while (os_gic3 && (os_gicd[0] >> 31)) {
        os_pause();
    }
    os_gicd[0] = os_gic3 ? 0x12 : 1;
    while (os_gic3 && (os_gicd[0] >> 31)) {
        os_pause();
    }
}

/* the interrupt taken, 1020-1023 for none */
static uint32_t os_gic_ack(void) {
    uint64_t iar;
    if (os_gic3) {
        __asm__ volatile("mrs %0, " OS_ICC_IAR1 : "=r"(iar));
    } else {
        iar = os_gicc[0x0C / 4];
    }
    return (uint32_t)iar;
}

static void os_gic_eoi(uint32_t iar) {
    if (os_gic3) {
        __asm__ volatile("msr " OS_ICC_EOIR1 ", %0\n  isb" ::"r"((uint64_t)iar));
    } else {
        os_gicc[0x10 / 4] = iar;
    }
}

static void os_timer_next(void) {
    uint64_t t = os_hz / 1000;
    __asm__ volatile("msr cntv_tval_el0, %0" ::"r"(t));
}

static void os_core_quiet(void) {
    __asm__ volatile("msr cntv_ctl_el0, %0\n  isb" ::"r"((uint64_t)0));
    if (os_gic3) {
        __asm__ volatile("msr " OS_ICC_IGRPEN1 ", xzr\n  isb");
    } else if (os_gicc) {
        os_gicc[0] = 0;
    }
}

/* SGI 1. GICv3: to the core's affinity, Aff0 split into the range
 * selector and the target list bit. */
static void os_send_resched(struct os_core *c) {
    if (os_gic3) {
        uint64_t m = c->hwid, a0 = m & 0xFF;
        uint64_t v = (m >> 32 & 0xFF) << 48 | (a0 >> 4) << 44 | (m >> 16 & 0xFF) << 32 | 1ull << 24 | (m >> 8 & 0xFF) << 16
                     | 1ull << (a0 & 15);
        __asm__ volatile("dsb ishst\n  msr " OS_ICC_SGI1R ", %0\n  isb" ::"r"(v) : "memory");
    } else if (os_gicd && c->gic_if) {
        __asm__ volatile("dsb ishst" ::: "memory");
        os_gicd[0xF00 / 4] = c->gic_if << 16 | 1;
    }
}

static uint64_t os_self_hwid(void) {
    uint64_t m;
    __asm__ volatile("mrs %0, mpidr_el1" : "=r"(m));
    return m & 0xFF00FFFFFFull;
}
#else
static int os_sbi_timer, os_sbi_ipi, os_sbi_hsm;

static void os_timer_next(void) { os_sbi(OS_SBI_TIME, 0, (long)(os_counter() + os_hz / 1000), 0, 0); }

static void os_core_irqs(struct os_core *c) {
    if (os_sbi_timer) {
        __asm__ volatile("csrc sie, %0\n  csrs sie, %1" ::"r"((uintptr_t)0x200), "r"((uintptr_t)0x22));
        os_timer_next();
        c->ticks = 1;
    } else if (os_sbi_ipi) {
        __asm__ volatile("csrs sie, %0" ::"r"((uintptr_t)0x2));
    }
}

static void os_core_quiet(void) {
    if (os_sbi_timer) {
        os_sbi(OS_SBI_TIME, 0, -1, 0, 0);
    }
    __asm__ volatile("csrw sie, zero" ::: "memory");
}

static void os_send_resched(struct os_core *c) {
    if (os_sbi_ipi) {
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
        os_sbi(OS_SBI_IPI, 0, 1, (long)c->hwid, 0);
    }
}

static uint64_t os_self_hwid(void) { return os_boot_hart; }
#endif

static void os_send_stop(struct os_core *c) { os_send_resched(c); }

static void os_timer_stop(void) { os_core_quiet(); }

/* A wake-up or a stop. */
static void os_wakeup(struct os_core *c) {
    if (os_stop_here(c)) {
        os_core_stop(c);
    }
    if (c->current != c->idle) {
        os_schedule(1, 0);
    }
}

/* armrv_trap.h's interrupt entry, interrupts off, the frame on the
 * interrupted stack. Before the scheduler owns the machine an interrupt is a
 * stray (os_trap_stray). */
__attribute__((used)) void os_trap_irq(uintptr_t cause, void *frame) {
    if (!__atomic_load_n(&os_own, __ATOMIC_ACQUIRE)) {
        os_trap_stray(cause, frame);
        return;
    }
    struct os_core *c = os_this_core();
#if defined(__aarch64__)
    (void)cause;
    uint32_t iar = os_gic_ack(), id = iar & (os_gic3 ? 0xFFFFFF : 0x3FF);
    if (id - 1020 < 4) {
        return;
    }
    os_gic_eoi(iar);
    if (id == 27) {
        os_timer_next();
        os_tick(c);
    } else if (id == 1) {
        os_wakeup(c);
    }
#else
    uintptr_t code = cause & 63;
    if (code == 5) {
        os_timer_next();
        os_tick(c);
    } else if (code == 1) {
        __asm__ volatile("csrc sip, %0" ::"r"((uintptr_t)2));
        os_wakeup(c);
    } else {
        os_trap_stray(cause, frame);
    }
#endif
}

#if defined(OS_UEFI)
extern volatile uint32_t os_trap_fw_wrap;

/* armrv_trap.h's tail of an interrupt the firmware handled, before
 * ExitBootServices: rec is the interrupted x16, x17 (t0, t1), pc and
 * status. Only the boot core runs then. On aarch64 x18 is the running
 * thread's only in the image's code, and not right after a firmware call
 * returns (os_uefi_gate sets it again): no switch until it is. */
__attribute__((used)) void os_trap_fw_tail(uintptr_t *rec) {
    struct os_core *c = OS_BSP;
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE) || !os_pc_in_image(rec[2])) {
        return;
    }
#if defined(__aarch64__) && !defined(__ELF__)
    void *tp;
    __asm__ volatile("mov %0, x18" : "=r"(tp));
    if (!c->current || tp != c->current->tp) {
        return;
    }
#endif
    os_fw_tail(c, rec[2], 0);
}
#endif

/* --- finding the cores --- */

struct os_cores_walk {
    uint64_t            *ids;
    int                  n, max;
    uint32_t             root_cells, root_size, cpus_cells;
    uint64_t             cur;
    int                  cur_reg, cur_off;
    const unsigned char *reg; /* the depth-2 node's reg, and whether it is a GICv2 (2) or v3 (3) */
    uint32_t             reg_len, gicr_regions;
    int                  gic;
};

/* /cpus/cpu@*: `reg` (the hart id, or MPIDR's affinity) unless `status` is
 * not "okay"; /psci's method; the first GIC node's reg: a GICv2's
 * distributor and CPU interface, a GICv3's distributor and redistributor
 * regions (#redistributor-regions, 1 by default). A node's properties come
 * in any order, so each is settled at the node's end. */
static int os_cores_prop(void *ctx, const struct os_fdt_at *at) {
    struct os_cores_walk *w = (struct os_cores_walk *)ctx;
    if (at->depth == 3 && os_fdt_same(at->names[2], "cpus") && os_fdt_named(at->names[3], "cpu")) {
        if (!at->prop) {
            if (w->cur_reg && !w->cur_off && w->n < w->max) {
                w->ids[w->n++] = w->cur;
            }
            w->cur_reg = w->cur_off = 0;
        } else if (os_fdt_same(at->prop, "reg") && w->cpus_cells <= 2 && at->len >= 4 * w->cpus_cells) {
            w->cur     = os_fdt_cells(at->val, w->cpus_cells);
            w->cur_reg = 1;
        } else if (os_fdt_same(at->prop, "status")) {
            w->cur_off = !os_fdt_same((const char *)at->val, "okay") && !os_fdt_same((const char *)at->val, "ok");
        }
        return 0;
    }
    if (at->depth == 2 && !at->prop) {
#if defined(__aarch64__)
        uint32_t ac = w->root_cells, sc = w->root_size, one = 4 * (ac + sc);
        if (w->gic && !os_gicd && w->reg && ac <= 2 && sc <= 2 && w->reg_len >= 2 * one) {
            os_gicd = (volatile uint32_t *)(uintptr_t)os_fdt_cells(w->reg, ac);
            if (w->gic == 2) {
                os_gicc = (volatile uint32_t *)(uintptr_t)os_fdt_cells(w->reg + one, ac);
            }
            uint32_t n = w->gicr_regions ? w->gicr_regions : 1;
            for (uint32_t i = 0; w->gic == 3 && i < n && i < 4 && (i + 2) * one <= w->reg_len; ++i) {
                const unsigned char *at  = w->reg + (i + 1) * one;
                os_gicr[i].base         = (uintptr_t)os_fdt_cells(at, ac);
                os_gicr[i].len          = (uintptr_t)os_fdt_cells(at + 4 * ac, sc);
                os_gicr_n               = (int)i + 1;
            }
            os_gic3 = w->gic == 3;
        }
#endif
        w->reg          = 0;
        w->gic          = 0;
        w->gicr_regions = 0;
        return 0;
    }
    if (!at->prop) {
        return 0;
    }
    if (at->depth == 1 && os_fdt_same(at->prop, "#address-cells")) {
        w->root_cells = os_fdt_be32(at->val);
    } else if (at->depth == 1 && os_fdt_same(at->prop, "#size-cells")) {
        w->root_size = os_fdt_be32(at->val);
    } else if (at->depth == 2 && os_fdt_same(at->names[2], "cpus") && os_fdt_same(at->prop, "#address-cells")) {
        w->cpus_cells = os_fdt_be32(at->val);
    } else if (at->depth == 2 && os_fdt_same(at->prop, "reg")) {
        w->reg     = at->val;
        w->reg_len = at->len;
#if defined(__aarch64__)
    } else if (at->depth == 2 && os_fdt_same(at->prop, "compatible")) {
        w->gic = os_fdt_has(at, "arm,gic-v3")                                                                    ? 3
                 : os_fdt_has(at, "arm,cortex-a15-gic") || os_fdt_has(at, "arm,gic-400") || os_fdt_has(at, "arm,cortex-a9-gic") ? 2
                                                                                                                       : 0;
    } else if (at->depth == 2 && os_fdt_same(at->prop, "#redistributor-regions")) {
        w->gicr_regions = os_fdt_be32(at->val);
    } else if (at->depth == 2 && os_fdt_named(at->names[2], "psci") && os_fdt_same(at->prop, "method")) {
        os_has_psci = 1;
        os_psci_hvc = os_fdt_same((const char *)at->val, "hvc");
#endif
    }
    return 0;
}

#if defined(__aarch64__) && defined(OS_UEFI)
/* ACPI: the MADT's enabled GICC entries (MPIDR at 68, the CPU interface's
 * base at 32, the core's redistributor at 60; flags bit 0), its GICD entry
 * (base at 8, version at 20: 2 or 3/4, 0 for the distributor's own
 * PIDR2.ArchRev) and GICR entries (a redistributor region, base at 4,
 * length at 12), which replace the GICC entries' redistributors; and the
 * FADT's ARM boot flags (at 129: bit 0 PSCI, bit 1 through hvc). -1 with no
 * MADT. */
static int os_madt_cores(uint64_t *ids, int max) {
    const unsigned char *m = os_acpi_find((const unsigned char *)os_uefi_acpi_rsdp(), "APIC");
    if (!m) {
        return -1;
    }
    int                  n = 0, ver = 0, own_rd = 0;
    uintptr_t            gicd = 0, gicc = 0;
    const unsigned char *e;
    for (uint32_t at = 0; (e = os_madt_next(m, &at));) {
        uint32_t l = e[1];
        if (e[0] == 0x0B && l >= 76) {
            if (!gicc) {
                gicc = (uintptr_t)os_ld64(e + 32);
            }
            if ((os_ld32(e + 12) & 1) && n < max) {
                ids[n++] = os_ld64(e + 68) & 0xFF00FFFFFFull;
                uintptr_t rd = (uintptr_t)os_ld64(e + 60);
                if (rd && !own_rd && os_gicr_n < 4) {
                    os_gicr[os_gicr_n].base  = rd;
                    os_gicr[os_gicr_n++].len = 0x20000; /* the walk stops at the frame marked last */
                }
            }
        } else if (e[0] == 0x0C && l >= 21) {
            gicd = (uintptr_t)os_ld64(e + 8);
            ver  = e[20];
        } else if (e[0] == 0x0E && l >= 16) {
            if (!own_rd) {
                own_rd    = 1;
                os_gicr_n = 0;
            }
            if (os_gicr_n < 4) {
                os_gicr[os_gicr_n].base  = (uintptr_t)os_ld64(e + 4);
                os_gicr[os_gicr_n++].len = os_ld32(e + 12);
            }
        }
    }
    if (gicd && ver == 0) {
        ver = (int)(((volatile uint32_t *)gicd)[0xFFE8 / 4] >> 4 & 0xF);
    }
    if (gicd && gicc && ver == 2) {
        os_gicd = (volatile uint32_t *)gicd;
        os_gicc = (volatile uint32_t *)gicc;
    } else if (gicd && (ver == 3 || ver == 4) && os_gicr_n) {
        os_gicd = (volatile uint32_t *)gicd;
        os_gic3 = 1;
    }
    const unsigned char *f = os_acpi_find((const unsigned char *)os_uefi_acpi_rsdp(), "FACP");
    if (f && os_ld32(f + 4) >= 131) {
        uint16_t flags = (uint16_t)(f[129] | f[130] << 8);
        os_has_psci    = flags & 1;
        os_psci_hvc    = (flags >> 1) & 1;
    }
    return n;
}
#endif

/* The cores the firmware lists, this one included; their interrupt
 * controller and their start method too. */
static int os_cores_listed(uint64_t *ids, int max) {
#if defined(__aarch64__) && defined(OS_UEFI)
    int n = os_madt_cores(ids, max);
    if (n >= 0) {
        return n;
    }
#endif
    struct os_cores_walk w;
    memset(&w, 0, sizeof w);
    w.ids        = ids;
    w.max        = max;
    w.root_cells = 2;
    w.root_size  = 1;
    w.cpus_cells = 1;
    os_fdt_walk(os_tree(), os_cores_prop, &w);
    return w.n;
}

/* --- starting the cores --- */

/* A started core's first C, on its boot stack with its thread register set:
 * its vectors and interrupts, ONLINE, then its idle thread. One that finds
 * itself no longer STARTING (late) halts for good on that stack, which is
 * never freed. */
__attribute__((used, noreturn)) void os_core_main(struct os_core *c) {
    os_trap_install();
    uint32_t want = OS_CORE_STARTING;
    if (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) != OS_CORE_STARTING) {
        os_halt();
    }
    os_core_irqs(c);
    if (!__atomic_compare_exchange_n(&c->state, &want, OS_CORE_ONLINE, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        os_core_quiet();
        os_halt();
    }
    void *dropped;
    os_ctx_switch(&dropped, c->idle->sp);
    __builtin_unreachable();
}

/* Asks the firmware to start core `c` at os_core_entry; 0 when it refuses
 * (PSCI's ALREADY_ON and ON_PENDING are waited for, as SBI's success is). */
static int os_core_start(struct os_core *c) {
    struct os_boot *b = &c->boot;
    b->sp             = (uint64_t)(uintptr_t)c->boot_top;
    b->tp             = (uint64_t)(uintptr_t)c->idle->tp;
    b->core           = (uint64_t)(uintptr_t)c;
#if defined(__aarch64__)
    __asm__ volatile("mrs %0, ttbr0_el1\n  mrs %1, tcr_el1\n  mrs %2, mair_el1\n  mrs %3, sctlr_el1"
                     : "=r"(b->ttbr), "=r"(b->tcr), "=r"(b->mair), "=r"(b->sctlr));
    /* the core reads it with its caches off */
    for (uintptr_t p = (uintptr_t)b & ~(uintptr_t)63; p < (uintptr_t)(b + 1); p += 64) {
        __asm__ volatile("dc civac, %0" ::"r"(p) : "memory");
    }
    __asm__ volatile("dsb sy" ::: "memory");
    __atomic_store_n(&c->state, OS_CORE_STARTING, __ATOMIC_RELEASE);
    int64_t r = os_psci(os_psci_hvc, 0xC4000003u, c->hwid, (uint64_t)(uintptr_t)os_core_entry, (uint64_t)(uintptr_t)b);
    return r == 0 || r == -4 || r == -5;
#else
    __asm__ volatile("csrr %0, satp\n  mv %1, gp" : "=r"(b->ttbr), "=r"(b->gp));
    __atomic_store_n(&c->state, OS_CORE_STARTING, __ATOMIC_RELEASE);
    return os_sbi(OS_SBI_HSM, 0, (long)c->hwid, (long)(uintptr_t)os_core_entry, (long)(uintptr_t)b).err == 0;
#endif
}

/* The boot core takes the machine: its vectors, the interrupt controller,
 * its timer; then every other listed core is started, each given 100 ms to
 * come online (else FAILED). Interrupts off; the caller turns them on. */
static void os_own_machine(void) {
    static uint64_t ids[OS_MAX_CORES];
    os_trap_install();
#if defined(__riscv)
    if (!os_trap_mmode) {
        os_sbi_timer = os_sbi_has(OS_SBI_TIME);
        os_sbi_ipi   = os_sbi_has(OS_SBI_IPI);
        os_sbi_hsm   = os_sbi_has(OS_SBI_HSM);
    }
#endif
    int n = os_cores_listed(ids, OS_MAX_CORES);
#if defined(__riscv)
    /* under UEFI the boot hart is the one HSM reports started: nothing else
     * runs yet */
    for (int i = 0; os_boot_hart == UINT64_MAX && os_sbi_hsm && i < n; ++i) {
        if (os_sbi(OS_SBI_HSM, 2, (long)ids[i], 0, 0).val == 0) {
            os_boot_hart = ids[i];
        }
    }
    int can_start = os_sbi_hsm && os_boot_hart != UINT64_MAX;
#else
    os_gic_on();
    int can_start = os_has_psci;
#endif
    OS_BSP->hwid = os_self_hwid();
    os_core_irqs(OS_BSP);
    __atomic_store_n(&os_own, 1, __ATOMIC_RELEASE);
    for (int i = 0; can_start && i < n; ++i) {
        if (ids[i] != OS_BSP->hwid && !os_core_new(ids[i])) {
            break;
        }
    }
    for (uint32_t i = 1; i < os_ncores; ++i) {
        if (!os_core_start(&os_cores[i])) {
            __atomic_store_n(&os_cores[i].state, OS_CORE_FAILED, __ATOMIC_RELEASE);
        }
    }
    uint64_t t0 = os_counter(), span = os_hz / 10;
    for (uint32_t i = 1; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        while (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_STARTING && os_counter() - t0 < span) {
            os_pause();
        }
        uint32_t want = OS_CORE_STARTING;
        __atomic_compare_exchange_n(&c->state, &want, OS_CORE_FAILED, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
    }
}

#elif !defined(OS_UEFI_LA) /* one core */

static void os_send_resched(struct os_core *c) { (void)c; }
static void os_send_stop(struct os_core *c) { (void)c; }

#endif /* OS_X86 */

/* --- loongarch64 UEFI: interrupts and the other cores ------------------------
 *
 *   Every exception and interrupt enters at EENTRY (ECFG.VS 0), a CSR of
 *   each core. Two entries, each 4 KiB aligned, keep ERA, PRMD and t0 in
 *   32 bytes on the interrupted stack, and the fourth word says which:
 *
 *     os_la_vec      the boot core before ExitBootServices. An interrupt
 *                    still goes to the firmware's entry, with PRMD.PIE
 *                    cleared and ERA aimed at os_la_tail, so the firmware's
 *                    ertn lands there with interrupts off and the
 *                    interrupted registers but t0; an exception goes to the
 *                    firmware untouched but for t0.
 *     os_la_vec_own  every other core, and the boot core after
 *                    ExitBootServices: straight to the tail. Its stable
 *                    timer (TCFG) ticks at 1 kHz, and the IPI of the IOCSR
 *                    space carries the scheduler's wake-up and stop.
 *
 *   The tail saves the whole context (r1-r31, all 32 vector registers in
 *   full, fcsr0, fcc0-7), so os_la_trap may switch threads; a preempted
 *   thread's 32 bytes stay on its stack until it runs again. No save
 *   register (KS*) is used: KS0 and KS1 are the firmware's, and the psABI
 *   has no red zone.
 *
 *   The other cores: the firmware's MP Services know only the boot core;
 *   the others wait in the firmware's start code for a mailbox entry and an
 *   IPI (EDK2's OvmfPkg/LoongArchVirt Sec: MBUF0 is the entry, MBUF3 zero
 *   enters it with interrupts off). The MADT's core PIC entries list them.
 *   Each enters os_la_ap_entry in direct address mode, takes the boot
 *   core's address translation and the vector units, and runs its idle
 *   thread. Before ExitBootServices a core that stops (the image returns,
 *   or a crash) goes back to the firmware's state and waits in a reserved
 *   page as the start code waited; after it, it halts. With MP Services
 *   that do list other cores the cores are the firmware's until
 *   ExitBootServices, and the scheduler starts them after it (os_la_own).
 *   Before ExitBootServices an exception in the image is the runtime's
 *   (os_fault, so the program's handlers run); one outside it goes on to
 *   the firmware's entry. */

#if defined(OS_UEFI_LA)

#define OS_LA_TI         (1u << 11) /* ESTAT.IS and ECFG.LIE: the stable timer */
#define OS_LA_IPI        (1u << 12) /* the same: the IPI */
#define OS_LA_IPI_RESCHED 0         /* IPI_STATUS bits */
#define OS_LA_IPI_STOP    1

#define OS_LA_CSRRD(n)                                                                                                 \
    ({                                                                                                                 \
        uint64_t v_;                                                                                                   \
        __asm__ volatile("csrrd %0, " #n : "=r"(v_));                                                                  \
        v_;                                                                                                            \
    })
#define OS_LA_CSRWR(n, v)                                                                                              \
    do {                                                                                                               \
        uint64_t v_ = (v);                                                                                             \
        __asm__ volatile("csrwr %0, " #n : "+r"(v_)::"memory");                                                        \
    } while (0)
/* the mask in $t0: in $r0 or $r1 csrxchg would be csrrd or csrwr */
#define OS_LA_CSRXCHG(n, v, m)                                                                                         \
    do {                                                                                                               \
        uint64_t           v_                = (v);                                                                    \
        register uint64_t  m_ __asm__("$t0") = (m);                                                                    \
        __asm__ volatile("csrxchg %0, %1, " #n : "+r"(v_) : "r"(m_) : "memory");                                       \
    } while (0)

static inline uint32_t os_iocsr_r32(uintptr_t a) {
    uint32_t v;
    __asm__ volatile("iocsrrd.w %0, %1" : "=r"(v) : "r"(a));
    return v;
}
static inline void os_iocsr_w32(uint32_t v, uintptr_t a) { __asm__ volatile("iocsrwr.w %0, %1" ::"r"(v), "r"(a) : "memory"); }
static inline void os_iocsr_w64(uint64_t v, uintptr_t a) { __asm__ volatile("iocsrwr.d %0, %1" ::"r"(v), "r"(a) : "memory"); }

#if defined(__loongarch_sx)
#define OS_LA_VSAVE ".irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31\n  vst $vr\\n, $sp, 256+\\n*16\n.endr\n"
#define OS_LA_VLOAD ".irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31\n  vld $vr\\n, $sp, 256+\\n*16\n.endr\n"
#else
#define OS_LA_VSAVE ".irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31\n  fst.d $f\\n, $sp, 256+\\n*16\n.endr\n"
#define OS_LA_VLOAD ".irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31\n  fld.d $f\\n, $sp, 256+\\n*16\n.endr\n"
#endif
#define OS_LA_GPRS "1,2,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31"

uintptr_t os_la_fw_entry __attribute__((used)); /* the firmware's EENTRY */
uint64_t  os_la_euen __attribute__((used));     /* the boot core's vector units, for the others */
uintptr_t os_la_slot[512][2] __attribute__((used)); /* by core id: boot stack, record */
extern int os_uefi_exited;

/* The tail's frame, 784 bytes: r1-r31 at 8 * n (r3, the stack pointer, is
 * not kept), the vector registers from 256, fcsr0 at 768, fcc0-7 at 776.
 * The fourth word of the 32 bytes is the entry: 0 an interrupt the firmware
 * handled, 1 os_la_vec_own, 2 an exception before ExitBootServices; after
 * os_la_trap, nonzero sends the exception on to the firmware's entry, every
 * register as it was but t0.
 * os_la_ap_entry: a core the firmware's start code sends here, interrupts
 * off, translation off (direct address), its mailboxes cleared. It finds
 * its boot stack and record in os_la_slot by its own core id (CSR CPUID),
 * so a core that arrives late reads its own and never another core's; a1
 * and a2 get CRMD and EUEN as the firmware left them.
 * os_la_park_code: copied to the reserved page; a0 the stopped core's
 * state, a1 STOPPED, stored from there, so a core seen stopped runs no code
 * of the image again (it may be unloaded the next instant). */
__asm__(".text\n.p2align 12\n.globl os_la_vec\nos_la_vec:\n"
        "  addi.d $sp, $sp, -32\n  st.d $t0, $sp, 16\n  st.d $zero, $sp, 24\n"
        "  csrrd $t0, 0x6\n  st.d $t0, $sp, 0\n  csrrd $t0, 0x1\n  st.d $t0, $sp, 8\n"
        "  csrrd $t0, 0x5\n  bstrpick.d $t0, $t0, 21, 16\n  bnez $t0, 1f\n"
        "  ori $t0, $zero, 4\n  csrxchg $zero, $t0, 0x1\n"
        "  la.pcrel $t0, os_la_tail\n  csrwr $t0, 0x6\n"
        "  la.pcrel $t0, os_la_fw_entry\n  ld.d $t0, $t0, 0\n  jr $t0\n"
        "1:\n  ori $t0, $zero, 2\n  st.d $t0, $sp, 24\n  b os_la_tail\n"
        ".p2align 12\n.globl os_la_vec_own\nos_la_vec_own:\n"
        "  addi.d $sp, $sp, -32\n  st.d $t0, $sp, 16\n"
        "  csrrd $t0, 0x6\n  st.d $t0, $sp, 0\n  csrrd $t0, 0x1\n  st.d $t0, $sp, 8\n"
        "  ori $t0, $zero, 1\n  st.d $t0, $sp, 24\n  b os_la_tail\n"
        ".globl os_la_tail\nos_la_tail:\n"
        "  addi.d $sp, $sp, -784\n"
        ".irp n," OS_LA_GPRS "\n  st.d $r\\n, $sp, \\n*8\n.endr\n"
        OS_LA_VSAVE
        "  movfcsr2gr $t0, $fcsr0\n  st.d $t0, $sp, 768\n"
        "  movcf2gr $t1, $fcc0\n"
        ".irp n,1,2,3,4,5,6,7\n  movcf2gr $t0, $fcc\\n\n  bstrins.d $t1, $t0, \\n*8+7, \\n*8\n.endr\n"
        "  st.d $t1, $sp, 776\n"
        "  move $s0, $sp\n  bstrins.d $sp, $zero, 3, 0\n  addi.d $a0, $s0, 784\n"
        "  bl os_la_trap\n"
        "  move $sp, $s0\n"
        "  ld.d $t1, $sp, 776\n"
        ".irp n,0,1,2,3,4,5,6,7\n  bstrpick.d $t0, $t1, \\n*8+7, \\n*8\n  movgr2cf $fcc\\n, $t0\n.endr\n"
        "  ld.d $t0, $sp, 768\n  movgr2fcsr $fcsr0, $t0\n"
        OS_LA_VLOAD
        ".irp n," OS_LA_GPRS "\n  ld.d $r\\n, $sp, \\n*8\n.endr\n"
        "  addi.d $sp, $sp, 784\n"
        "  ld.d $t0, $sp, 0\n  csrwr $t0, 0x6\n  ld.d $t0, $sp, 8\n  csrwr $t0, 0x1\n"
        "  ld.d $t0, $sp, 24\n  bnez $t0, 2f\n  ld.d $t0, $sp, 16\n  addi.d $sp, $sp, 32\n  ertn\n"
        "2:\n  addi.d $sp, $sp, 32\n  la.pcrel $t0, os_la_fw_entry\n  ld.d $t0, $t0, 0\n  jr $t0\n"
        ".globl os_la_ap_entry\nos_la_ap_entry:\n"
        "  csrrd $a1, 0x0\n  csrrd $a2, 0x2\n"
        "  ori $t0, $zero, 0x1e0\n  ori $t1, $zero, 0xa0\n  csrxchg $t1, $t0, 0x0\n" /* DATF, DATM: coherent cached */
        "  la.pcrel $t0, os_la_euen\n  ld.d $t0, $t0, 0\n  csrwr $t0, 0x2\n"
        "  csrrd $t0, 0x20\n  andi $t0, $t0, 0x1ff\n  slli.d $t0, $t0, 4\n"
        "  la.pcrel $t1, os_la_slot\n  add.d $t0, $t0, $t1\n  ld.d $sp, $t0, 0\n  ld.d $a0, $t0, 8\n"
        "  bnez $a0, 1f\n2:\n  idle 0\n  b 2b\n1:\n"
        "  bl os_la_ap_main\n  break 1\n"
        ".globl os_la_park_code\nos_la_park_code:\n"
        "  dbar 0\n  st.w $a1, $a0, 0\n  dbar 0\n"
        "  ori $t0, $zero, 4\n  csrxchg $t0, $t0, 0x0\n1:\n  idle 0\n  b 1b\n"
        ".globl os_la_park_end\nos_la_park_end:\n");
extern unsigned char os_la_vec[], os_la_vec_own[], os_la_ap_entry[], os_la_park_code[], os_la_park_end[];

static int       os_la_wrapped;
static uintptr_t os_la_park;    /* the reserved page a stopped core waits in, before ExitBootServices */
static uint64_t  os_la_crmd;    /* the boot core's, for the others */

/* The boot core's address translation, which every core takes: ASID, the
 * page table bases and walker, the TLB refill entry and page size, the
 * direct map windows. */
#define OS_LA_MMU(X) X(0x18) X(0x19) X(0x1a) X(0x1c) X(0x1d) X(0x1e) X(0x88) X(0x8e) X(0x180) X(0x181) X(0x182) X(0x183)
static uint64_t os_la_mmu[12];

static void os_la_mmu_save(void) {
    int i = 0;
#define OS_LA_SAVE(n) os_la_mmu[i++] = OS_LA_CSRRD(n);
    OS_LA_MMU(OS_LA_SAVE)
#undef OS_LA_SAVE
    os_la_crmd = OS_LA_CSRRD(0x0);
}

static void os_la_mmu_load(void) {
    int i = 0;
#define OS_LA_LOAD(n) OS_LA_CSRWR(n, os_la_mmu[i++]);
    OS_LA_MMU(OS_LA_LOAD)
#undef OS_LA_LOAD
    __asm__ volatile("invtlb 0, $zero, $zero" ::: "memory");
    OS_LA_CSRWR(0x0, os_la_crmd & ~(uint64_t)7); /* PLV 0, interrupts off */
}

static void os_la_ipi(uint32_t hwid, unsigned int bit) {
    __asm__ volatile("dbar 0" ::: "memory"); /* the queues before the wake-up */
    os_iocsr_w32((1u << 31) | hwid << 16 | bit, 0x1040);
}

/* One of the 64-bit mailboxes of core `hwid`, written as two halves. */
static void os_la_mail(uint32_t hwid, unsigned int box, uint64_t v) {
    uint64_t to = (1ull << 31) | (uint64_t)hwid << 16;
    os_iocsr_w64(to | (uint64_t)(box * 2 + 1) << 2 | (v & 0xFFFFFFFF00000000ull), 0x1048);
    os_iocsr_w64(to | (uint64_t)(box * 2) << 2 | v << 32, 0x1048);
}

/* The boot core takes IPIs only once the firmware is gone: before, a ready
 * thread waits for its next timer interrupt. */
static void os_send_resched(struct os_core *c) {
    if (c == OS_BSP && !os_uefi_exited) {
        return;
    }
    os_la_ipi(c->hwid, OS_LA_IPI_RESCHED);
}

/* This core's own interrupts: the IPI and the stable timer at 1 kHz.
 * Interrupts off. */
static void os_la_irqs_on(struct os_core *c) {
    os_iocsr_w32(~0u, 0x100C);
    os_iocsr_w32(1u << OS_LA_IPI_RESCHED | 1u << OS_LA_IPI_STOP, 0x1004);
    OS_LA_CSRXCHG(0x4, OS_LA_TI | OS_LA_IPI, 0x1FFF);
    uint64_t n = (os_hz / 1000) & ~(uint64_t)3;
    OS_LA_CSRWR(0x44, 1);
    OS_LA_CSRWR(0x41, (n < 4 ? 4 : n) | 3); /* enabled, periodic */
    c->ticks = 1;
}

static void os_la_timer_off(void) {
    OS_LA_CSRWR(0x41, 0);
    os_this_core()->ticks = 0;
}

/* The firmware's EENTRY back on the boot core, before the image returns:
 * an entry left in an unloaded image is a crash in the firmware at its
 * next interrupt. */
static void os_la_unwrap(void) {
    uintptr_t f = os_irq_save();
    if (os_la_wrapped && !os_uefi_exited) {
        OS_LA_CSRWR(0xC, os_la_fw_entry);
        os_la_wrapped = 0;
    }
    os_irq_restore(f);
}

/* The stop is an IPI, taken only with interrupts on (there is no NMI): a
 * core inside a scheduler spinlock takes it once it has released the lock,
 * or sees the stop first at its next scheduler entry, tick or idle pass
 * (os_stop_here). The boot core takes none before ExitBootServices. */
static void os_send_stop(struct os_core *c) {
    if (c == OS_BSP && !os_uefi_exited) {
        return;
    }
    os_la_ipi(c->hwid, OS_LA_IPI_STOP);
}

/* A core this scheduler started stops before ExitBootServices: the
 * firmware's state back, its mailbox and IPIs clear, and the wait of the
 * firmware's start code, interrupts on, in the reserved page. */
__attribute__((noreturn)) static void os_la_park_core(struct os_core *c) {
    OS_LA_CSRWR(0x41, 0);
    OS_LA_CSRWR(0x44, 1);
    c->ticks = 0;
    for (uintptr_t box = 0x1020; box <= 0x1038; box += 8) {
        os_iocsr_w64(0, box);
    }
    os_iocsr_w32(~0u, 0x100C);
    os_iocsr_w32(c->la_ipi_en, 0x1004);
    OS_LA_CSRWR(0x4, c->la_ecfg);
    OS_LA_CSRWR(0xC, c->la_eentry);
    uint64_t          euen = c->la_euen, crmd = c->la_crmd & ~(uint64_t)4;
    register uint64_t at __asm__("$a0") = (uintptr_t)&c->state;
    register uint64_t v __asm__("$a1")  = OS_CORE_STOPPED;
    __asm__ volatile("csrwr %0, 0x2\n  csrwr %1, 0x0\n  ibar 0\n  jirl $zero, %2, 0"
                     : "+r"(euen), "+r"(crmd)
                     : "r"(os_la_park), "r"(at), "r"(v)
                     : "memory");
    __builtin_unreachable();
}

/* The first C of a started core, on its boot stack, interrupts off: what
 * the firmware had, then ONLINE, claimed against the starter's deadline
 * before anything else changes. A core that lost (late, marked FAILED)
 * goes back to the firmware's wait untouched, or halts after
 * ExitBootServices. Then the boot core's translation, the thread register,
 * its own entry and interrupts, and the idle thread. */
__attribute__((used, noreturn)) void os_la_ap_main(struct os_core *c, uint64_t crmd, uint64_t euen) {
    c->la_crmd   = crmd;
    c->la_euen   = euen;
    c->la_eentry = OS_LA_CSRRD(0xC);
    c->la_ecfg   = OS_LA_CSRRD(0x4);
    c->la_ipi_en = os_iocsr_r32(0x1004);
    uint32_t starting = OS_CORE_STARTING;
    if (!__atomic_compare_exchange_n(&c->state, &starting, OS_CORE_ONLINE, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        if (!os_uefi_exited && os_la_park) {
            os_la_park_core(c);
        }
        os_halt();
    }
    os_la_mmu_load();
    os_tls_set(c->idle->tp);
    OS_LA_CSRWR(0xC, (uintptr_t)os_la_vec_own);
    os_la_irqs_on(c);
    void *dropped;
    os_ctx_switch(&dropped, c->idle->sp);
    __builtin_unreachable();
}

/* The cores the MADT lists besides this one (core PIC entries, type 17:
 * flags at 11, bit 0 enabled; the core id at 7), each started through its
 * mailbox and given 100 ms to arrive. Interrupts on. */
static void os_la_smp_start(void) {
    if (!os_uefi_exited) {
        uint32_t  id;
        uintptr_t number;
        if (os_uefi_mp_list(&id, &number, 1) > 0) {
            return; /* the firmware's cores */
        }
    }
    const unsigned char *m = os_acpi_find((const unsigned char *)os_uefi_acpi_rsdp(), "APIC");
    if (!m) {
        return;
    }
    if (!os_uefi_exited) {
        os_la_park = os_uefi_reserved_page();
        if (!os_la_park) {
            return;
        }
        memcpy((void *)os_la_park, os_la_park_code, (size_t)(os_la_park_end - os_la_park_code));
        __asm__ volatile("ibar 0" ::: "memory");
    }
    uint32_t self = (uint32_t)OS_LA_CSRRD(0x20) & 0x1FF;
    OS_BSP->hwid  = self;
    os_la_euen    = OS_LA_CSRRD(0x2);
    os_la_mmu_save();
    const unsigned char *e;
    for (uint32_t at = 0; (e = os_madt_next(m, &at));) {
        uint32_t id = e[1] >= 15 ? os_ld32(e + 7) : self;
        if (e[0] == 17 && id != self && (os_ld32(e + 11) & 1)) {
            struct os_core *c = os_core_new(id);
            if (!c) {
                break;
            }
            __atomic_store_n(&c->state, OS_CORE_STARTING, __ATOMIC_RELEASE);
            if (id >= 512) {
                __atomic_store_n(&c->state, OS_CORE_FAILED, __ATOMIC_RELEASE);
                continue;
            }
            os_la_slot[id][0] = (uintptr_t)c->boot_top;
            os_la_slot[id][1] = (uintptr_t)c;
            os_la_mail(id, 3, 0);
            os_la_mail(id, 0, (uintptr_t)os_la_ap_entry);
            os_la_ipi(id, 0);
            uint64_t t0 = os_counter();
            while (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_STARTING && os_counter() - t0 < os_hz / 10) {
                os_pause();
            }
            uint32_t starting = OS_CORE_STARTING;
            __atomic_compare_exchange_n(&c->state, &starting, OS_CORE_FAILED, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
        }
    }
}

/* uefi_rt.c's os_uefi_vectors, from the start code while boot services are
 * up: EENTRY is sys's (os_la_vec), if both entries are page aligned and the
 * image's range is known, so a fault in the image is the runtime's and the
 * firmware's interrupts reach the scheduler; off: the firmware's back.
 * Without it the boot core only switches when a thread calls the
 * scheduler, and faults are the firmware's. */
void os_la_vectors(int on) {
    if (!on) {
        os_la_unwrap();
        return;
    }
    if (os_la_wrapped || os_uefi_exited || (((uintptr_t)os_la_vec | (uintptr_t)os_la_vec_own) & 0xFFF)
        || !os_img_range()) {
        return;
    }
    uintptr_t f    = os_irq_save();
    os_la_fw_entry = OS_LA_CSRRD(0xC);
    OS_LA_CSRWR(0xC, (uintptr_t)os_la_vec);
    os_la_wrapped = 1;
    os_irq_restore(f);
}

/* The boot core's own entry and interrupts once boot services are gone; and
 * the other cores, if MP Services listed them before (the firmware's then,
 * free now). */
static void os_la_own(void) {
    if (((uintptr_t)os_la_vec | (uintptr_t)os_la_vec_own) & 0xFFF) {
        return;
    }
    uintptr_t f = os_irq_save();
    if (!os_la_wrapped) {
        os_la_fw_entry = OS_LA_CSRRD(0xC);
        os_la_wrapped  = 1;
    }
    OS_LA_CSRWR(0xC, (uintptr_t)os_la_vec_own);
    os_la_irqs_on(OS_BSP);
    os_irq_restore(f);
    if (os_ncores == 1) {
        os_la_smp_start();
    }
}

/* Scheduler start: the boot core's entry (os_la_vectors, or its own after
 * ExitBootServices), then the other cores. */
static void os_la_start(void) {
    if (os_uefi_exited) {
        os_la_own();
        return;
    }
    os_la_vectors(1);
    if (os_la_wrapped) {
        os_la_smp_start();
    }
}

__attribute__((noreturn, cold)) static void os_la_fault(uint64_t estat, uintptr_t era) {
    static const char hex[] = "0123456789abcdef";
    char              msg[80] = "kairo: CPU exception ";
    size_t            n       = strlen(msg);
    unsigned int      ecode   = (unsigned int)(estat >> 16) & 0x3F;
    if (ecode >= 10) {
        msg[n++] = (char)('0' + ecode / 10);
    }
    msg[n++] = (char)('0' + ecode % 10);
    memcpy(msg + n, " at 0x", 6);
    n += 6;
    for (int s = 60; s >= 0; s -= 4) {
        msg[n++] = hex[(era >> s) & 0xF];
    }
    uint64_t badv = OS_LA_CSRRD(0x7);
    memcpy(msg + n, ", address 0x", 12);
    n += 12;
    for (int s = 60; s >= 0; s -= 4) {
        msg[n++] = hex[(badv >> s) & 0xF];
    }
    /* page faults and the bound check: SEGV; address and alignment errors:
     * BUS; the floating-point exception: FPE; the rest: ILL */
    int sig = ecode >= 1 && ecode <= 7  ? KAIRO_RT_SIG_SEGV
            : ecode == 8 || ecode == 9 ? KAIRO_RT_SIG_BUS
            : ecode == 10              ? KAIRO_RT_SIG_SEGV
            : ecode == 18              ? KAIRO_RT_SIG_FPE
                                       : KAIRO_RT_SIG_ILL;
    os_fault((const unsigned char *)msg, n, sig);
}

/* os_la_tail's C half, interrupts off; f: the saved ERA, PRMD, t0 and the
 * entry (os_la_tail). An exception before ExitBootServices whose pc is
 * outside the image is the firmware's: f[3] set sends it on. */
__attribute__((used)) void os_la_trap(uintptr_t *f) {
    uint64_t  estat = OS_LA_CSRRD(0x5);
    uintptr_t entry = f[3];
    f[3]            = 0;
    if (entry == 2) {
        if (os_pc_in_image(f[0])) {
            os_la_fault(estat, f[0]);
        }
        f[3] = 1;
        return;
    }
    if (entry == 0) {
        /* the vectors go in before the scheduler has a core record */
        if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
            os_fw_tail(os_this_core(), f[0], 0);
        }
        return;
    }
    struct os_core *c = os_this_core();
    if ((estat >> 16) & 0x3F) {
        os_la_fault(estat, f[0]);
    }
    if (estat & OS_LA_IPI) {
        os_iocsr_w32(os_iocsr_r32(0x1000), 0x100C);
        if (os_stop_here(c)) {
            os_core_stop(c);
        }
        if (c->current != c->idle) {
            os_schedule(1, 0);
        }
    }
    if (estat & OS_LA_TI) {
        OS_LA_CSRWR(0x44, 1);
        os_tick(c);
    }
}

#endif /* OS_UEFI_LA */

/* --- stopping the cores ---------------------------------------------------- */

/* Core `c` stops for good (a crash, or the program's end): a core lent by
 * UEFI's MP Services returns to the firmware, leaving whatever ran on it;
 * any other halts with interrupts off. */
__attribute__((noreturn)) static void os_core_stop(struct os_core *c) {
    os_irq_save();
#if defined(OS_UEFI_X86)
    void *sp = os_uefi_exited ? 0 : __atomic_exchange_n(&c->fw_sp, (void *)0, __ATOMIC_ACQ_REL);
    if (sp) {
        void *dropped;
        os_ctx_switch(&dropped, sp);
    }
#endif
#if defined(OS_UEFI_LA)
    if (c != OS_BSP && !os_uefi_exited && os_la_park) {
        os_la_park_core(c);
    }
#endif
    __atomic_store_n(&c->state, OS_CORE_STOPPED, __ATOMIC_RELEASE);
#if defined(OS_ARMRV)
    os_core_quiet(); /* nothing pending ends its wfi */
#endif
    os_halt();
}

/* The stop sent to every other online core (the boot core under UEFI's
 * boot services gets none), then a wait for each to leave ONLINE: 10 ms
 * and then an NMI on x86; elsewhere, with no NMI, up to 1 s (spec 6.3.3).
 * Returns how many are still ONLINE. Interrupts off. */
static uint32_t os_stop_cores(struct os_core *me) {
    uint32_t first = 0;
#if defined(OS_UEFI_X86) || defined(OS_UEFI_LA)
    first = os_uefi_exited ? 0 : 1;
#endif
#if defined(OS_X86)
    uint64_t span = os_hz / 100;
#else
    uint64_t span = os_hz;
#endif
    for (uint32_t i = first; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        if (c != me && __atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE) {
            os_send_stop(c);
        }
    }
    uint64_t t0   = os_counter();
    uint32_t left = 0;
    for (uint32_t i = first; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        if (c == me) {
            continue;
        }
        while (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE && os_counter() - t0 < span) {
            os_pause();
        }
        if (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE) {
#if defined(OS_X86)
            os_ipi(c->hwid, 0x400); /* NMI */
#endif
            ++left;
        }
    }
    return left;
}

/* Stops every other thread and core, once: from here only `keep` is
 * picked to run, so no preemption hands its core (or the firmware gate's
 * stack, which a crash's owner takes without the lock) to a thread that
 * was stopped. On a machine the scheduler owns the other cores get a
 * wake-up interrupt first, which each core takes outside its critical
 * sections, so none stops holding a lock; then an NMI to any core still
 * running after 10 ms (one that spins with interrupts off), which a core
 * inside a spinlock defers (os_nmi_leave). Under UEFI's boot services the
 * same for each lent core, which goes back to the firmware, dropping its
 * thread; the boot core gets neither: a crash's owner finishes there, and
 * the stop vector it takes announces the owner (os_core_loop). aarch64,
 * riscv64 and loongarch64 have no NMI: the stop interrupt alone, waited for
 * up to 1 s (os_stop_cores).
 * `keep` runs on. Interrupts off. */
static void os_stop_others(struct os_thr *keep) {
    /* claimed by one stopper (a crash and main's end may race): keep and
     * spare are set before any core sees os_stopping */
    static uint32_t claimed;
    uint32_t        none = 0;
    if (!__atomic_compare_exchange_n(&claimed, &none, 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        return;
    }
    struct os_core *me = os_this_core();
    os_stop_keep       = keep;
    os_stop_spare      = me;
    __atomic_store_n(&os_stopping, 1, __ATOMIC_RELEASE);
    os_stop_cores(me);
}

/* The crash gate's (nolibc_rt.c) winner: the other cores stop, so exactly
 * one report is written. Interrupts off.
 *
 * Under UEFI's boot services the report, the program's handlers and the
 * image's Exit belong to the boot core, and the firmware must have its
 * cores back first. A winner on a lent core hands its own context to the
 * boot core: it goes back to the firmware the way a stopped core does
 * (os_core_loop then sends the boot core the stop vector), and the boot
 * core resumes it here (os_crash_take), so the report and the handlers
 * run there with the arguments the crash came with. Nothing on the lent
 * core takes a scheduler lock or calls the firmware. A winner on the boot
 * core waits for the lent cores and puts the firmware's gates back
 * itself. */
static void os_thread_crash_stop_run(void) {
    struct os_thr *self = os_self();
    __atomic_store_n(&os_crash_thr, self, __ATOMIC_RELEASE);
    OS_COLD(os_stop_others)(self);
#if defined(OS_ARMRV) && defined(OS_UEFI)
    os_trap_fw_wrap = 0; /* the report and the image's Exit go through the firmware */
#endif
#if defined(OS_UEFI_X86)
    if (!os_uefi_exited) {
        struct os_core *c = os_this_core();
        if (c == OS_BSP) {
            os_fw_quiesce();
            return;
        }
        if (os_sl_core == c) {
            os_sl_unlock(); /* a crash inside the scheduler: the boot core needs SL */
        }
        void *sp = __atomic_exchange_n(&c->fw_sp, (void *)0, __ATOMIC_ACQ_REL);
        if (sp) {
            c->handoff = self;
            os_vec_save(self->vec);
            os_ctx_switch(&self->sp, sp);
            /* on the boot core now */
            os_vec_restore(self->vec);
        }
    }
#endif
}

void os_thread_crash_stop(void) {
    if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        OS_COLD(os_thread_crash_stop_run)();
    }
}

/* --- the idle thread and the start --------------------------------------- */

/* Takes the head of the ready queue (the pinned one first on the boot
 * core) whenever there is one; else ends the waits that timed out and
 * halts until an interrupt: its own tick, the firmware's timer on the boot
 * core while boot services are up, or the wake-up a ready thread sends.
 * A core with nothing to wake it polls. A lent core asked back returns to
 * the firmware from here and resumes here when lent again. Never
 * allocates, never waits. */
static void os_idle_main_fn(void *unused) {
    (void)unused;
    for (;;) {
        uintptr_t       f = os_irq_save();
        struct os_core *c = os_this_core();
        if (os_stop_here(c)) {
            os_core_stop(c);
        }
#if defined(OS_UEFI_X86)
        if (c->recall) {
            c->recall = 0;
            void *sp  = __atomic_exchange_n(&c->fw_sp, (void *)0, __ATOMIC_ACQ_REL);
            if (sp) {
                os_vec_save(c->idle->vec);
                os_ctx_switch(&c->idle->sp, sp);
                os_vec_restore(c->idle->vec);
            }
            os_irq_restore(f);
            continue;
        }
        if (c == OS_BSP && os_crash_due(c)) {
            os_crash_take(c);
        }
#endif
        os_canary_check(c->idle);
        os_timeouts();
        os_sl_lock();
        uint64_t bit = 1ull << (c->index % 64);
        os_idle_mask[c->index / 64] &= ~bit;
        struct os_thr *next = os_pick(c);
        if (next) {
            c->unlock[0] = &os_sl;
            os_switch(c, c->idle, next);
        } else {
            os_idle_mask[c->index / 64] |= bit;
            os_sl_unlock();
#if defined(OS_BARE_X86)
            int wakes = c->ticks;
#elif defined(OS_UEFI_X86) || defined(OS_UEFI_LA)
            int wakes = c->ticks || (c == OS_BSP && !os_uefi_exited);
#elif defined(OS_UEFI)
            /* the firmware's timer wakes a halt while boot services are up,
             * the core's own after ExitBootServices; without one the
             * deadlines are polled */
            int wakes = c->ticks || !os_uefi_exited;
#else
            int wakes = c->ticks; /* the virt board: the core's own timer */
#endif
            if (wakes) {
                os_idle_halt();
            } else {
                os_pause();
            }
        }
        os_irq_restore(f);
    }
}

void os_thread_start(void);
void os_tls_run_dtors(void);


/* One block for a thread: guard page (x86_64, see above), canary, stack,
 * record, vector area, TLS. */
static struct os_thr *os_thr_alloc(size_t stack) {
#if defined(__x86_64__)
    /* kept even before sys owns the tables: os_guard_all unmaps it then */
    size_t guard = OS_GUARD;
#else
    size_t guard = 0;
#endif
    size_t rec = os_round(sizeof(struct os_thr), 64);
#if defined(OS_X86)
    size_t vec = os_round(os_vec_size, 64);
#else
    size_t vec = 0;
#endif
    size_t tls = os_round(os_tls_block_size(), 64) + os_tls_block_align();
    size_t total;
#if defined(OS_CODE16)
    /* the stack and the thread register's stub under 64 KiB, the rest from
     * the heap (see the 16-bit notes) */
    (void)guard;
    size_t low = OS_CANARY + stack + 16;
    if (stack > 0x10000 || __builtin_add_overflow(rec + vec, tls, &total)) {
        return 0;
    }
    unsigned char *lo = os_low_alloc(low, 16);
    unsigned char *b  = lo ? (unsigned char *)mi_malloc_aligned(total, 64) : 0;
    if (!b) {
        if (lo) {
            os_low_free(lo, low);
        }
        return 0;
    }
    struct os_thr *t   = (struct os_thr *)b;
    unsigned char *top = lo + OS_CANARY + stack;
#else
    if (__builtin_add_overflow(guard + OS_CANARY, stack, &total) || __builtin_add_overflow(total, rec + vec, &total)
        || __builtin_add_overflow(total, tls, &total)) {
        return 0;
    }
    unsigned char *b = (unsigned char *)mi_malloc_aligned(total, 4096);
    if (!b) {
        return 0;
    }
    struct os_thr *t   = (struct os_thr *)(b + guard + OS_CANARY + stack);
    unsigned char *lo  = b + guard;
    unsigned char *top = (unsigned char *)t;
#endif
    memset(t, 0, sizeof *t);
    t->block    = b;
    t->stack_lo = lo;
    t->stack_hi = top;
    t->heap_idx = ~0u;
#if defined(OS_X86)
    t->vec = (unsigned char *)t + rec;
    os_vec_new(t->vec);
#endif
    unsigned char *tb = (unsigned char *)os_round((uintptr_t)t + rec + vec, os_tls_block_align());
#if defined(OS_CODE16)
    ((uintptr_t *)top)[0] = (uintptr_t)os_tls_block_init(tb);
    t->tp                 = top;
#else
    t->tp = os_tls_block_init(tb);
#endif
    *os_self_slot(t->tp) = t;
    os_canary_set(t->stack_lo);
    t->sp = os_frame_new((unsigned char *)((uintptr_t)top & ~(uintptr_t)15), os_thr_entry);
#if defined(__x86_64__)
    os_guard_new(t);
#endif
    return t;
}

/* Frees a thread's block, its guard page mapped again first: the heap
 * reuses the memory. */
static void os_thr_free(struct os_thr *t) {
#if defined(__x86_64__)
    if (t->guard) {
        uint64_t *none[OS_PT_SPARES] = {0};
        os_guard_mark((uintptr_t)t->guard, 1, none);
    } else {
        os_guard_forget(t);
    }
#endif
#if defined(OS_CODE16)
    os_low_free(t->stack_lo, (size_t)(t->stack_hi + 16 - t->stack_lo));
#endif
    mi_free(t->block);
}

extern void *os_main_tp;

#if defined(OS_SCHED)
/* The main thread's record, found through its thread register. 16-bit code
 * does it at the first create: a program with no thread links no record. */
static void os_main_thr_attach(void) {
    os_main_thr.tp            = os_main_tp;
    *os_self_slot(os_main_tp) = &os_main_thr;
}
#endif

/* The first create: the clock, the vector state's form, the main thread's
 * area, the boot core's idle thread, then the other cores and the timers
 * (x86). */
static int os_sched_start(void) {
    /* every deadline divides by it: sys hands it over before the first
     * create, and raises Unsupported where nothing knows it */
    if (!__atomic_load_n(&os_hz, __ATOMIC_ACQUIRE)) {
        os_thr_die("kairo: the scheduler was started without the counter's rate");
    }
#if defined(OS_X86)
    os_vec_init();
    /* zeroed: XRSTOR faults on a header that was never written */
    os_main_thr.vec = mi_zalloc_aligned(os_round(os_vec_size, 64), 64);
    if (!os_main_thr.vec) {
        return 0;
    }
#endif
    if (!os_heap_reserve(8)) {
        return 0;
    }
#if defined(__x86_64__)
    os_x86_pf_hook = os_guard_fault;
#if defined(OS_UEFI_X86)
    if (os_uefi_exited)
#endif
    {
        uintptr_t f = os_irq_save();
        os_pt_take(0);
        os_irq_restore(f);
    }
#endif
#if defined(OS_UEFI)
    os_fw_stack = (unsigned char *)mi_malloc_aligned(OS_FW_STACK, 64);
    if (!os_fw_stack) {
        return 0;
    }
#endif
    struct os_thr *idle = os_thr_alloc(OS_IDLE_STACK);
    if (!idle) {
        return 0;
    }
    struct os_core *c = OS_BSP;
    idle->id          = 0;
    idle->entry       = os_idle_main_fn;
    idle->core        = c;
    memcpy(idle->name, "idle", 5);
    c->index   = 0;
    c->state   = OS_CORE_ONLINE;
    c->current = &os_main_thr;
    c->idle    = idle;
#if defined(OS_CODE16)
    os_main_thr_attach();
    OS_COLD_LIST(OS_COLD_FILL)
#endif
    __atomic_store_n(&os_started, 1, __ATOMIC_RELEASE);
#if defined(OS_BARE_X86)
    os_irq_save();
    os_smp_bare_start();
    __asm__ volatile("sti" ::: "memory");
#elif defined(OS_UEFI_X86)
    if (os_uefi_exited) {
        os_irq_save();
        os_smp_own_start();
        __asm__ volatile("sti" ::: "memory");
    } else {
        os_smp_fw_start();
    }
#elif defined(OS_ARMRV)
#if defined(OS_UEFI)
    if (!os_uefi_exited) {
        os_trap_fw_wrap = os_img_range();
    } else
#endif
    {
        os_irq_save();
        os_own_machine();
        os_irq_restore(1);
    }
#elif defined(OS_UEFI_LA)
    os_la_start();
#endif
    return 1;
}

/* A new thread's first C: the rest of the switch, interrupts on, entry,
 * then the end. */
__attribute__((used, noreturn)) void os_thread_start(void) {
    struct os_thr *self = os_self();
#if defined(OS_X86)
    os_vec_restore(self->vec);
#endif
    os_finish_switch();
    os_irq_restore(1);
    self->entry(self->arg);
    os_canary_check(self);
    os_tls_run_dtors();
    mi_thread_done();
    __atomic_add_fetch(&os_dying, 1, __ATOMIC_RELEASE);
    __atomic_store_n(&self->done, 1, __ATOMIC_RELEASE);
    os_thread_wake(&self->done, 1);
    os_irq_save();
    os_sl_lock();
    self->state            = OS_DEAD;
    os_this_core()->dead   = self;
    os_sl_unlock();
    os_schedule(0, 0);
    __builtin_unreachable();
}

/* --- UEFI: ExitBootServices and the image's return ---------------------------- */

/* uefi_rt.c calls these on the boot core, inside the firmware gate, around
 * ExitBootServices: before, the boot core keeps its thread, every
 * lent core is asked back (its thread goes to the ready queue) and the
 * trampoline page is taken while pages can be had; after success the boot
 * core takes its own tables and timer and starts every core by INIT-SIPI;
 * after failure the cores are lent again. */
void os_thread_ebs_before(void) {
#if defined(OS_UEFI_X86)
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        /* a scheduler started after the exit can no longer ask MP Services
         * for the cores or the firmware for a low page */
        uintptr_t numbers[OS_MAX_CORES];
        os_mp_n = os_uefi_mp_list(os_mp_ids, numbers, OS_MAX_CORES - 1);
        if (os_mp_n > 0 && !os_ap_page) {
            os_ap_page = os_uefi_low_page();
        }
#if defined(__x86_64__)
        if (!os_pt_page) {
            os_pt_page = os_uefi_low_page();
        }
#endif
        return;
    }
#if defined(__x86_64__)
    os_pt_pool_fill(); /* before the freeze: it may wait for the heap */
#endif
    os_frozen = 1;
    os_fw_take_back();
    if (os_ncores > 1 && !os_ap_page) {
        os_ap_page = os_uefi_low_page();
    }
#if defined(__x86_64__)
    if (!os_pt_page) {
        os_pt_page = os_uefi_low_page();
    }
#endif
#elif defined(OS_ARMRV) && defined(OS_UEFI)
    os_trap_fw_wrap = 0; /* the boot core keeps its thread */
#endif
}

void os_thread_ebs_after(int ok) {
#if defined(OS_UEFI_X86)
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return;
    }
    uintptr_t f = os_irq_save();
    if (ok) {
        os_own_phase();
    } else {
        for (uint32_t i = 1; i < os_ncores; ++i) {
            if (os_cores[i].state == OS_CORE_FIRMWARE) {
                os_cores[i].fw_sp = 0;
                os_fw_lend(&os_cores[i]);
            }
        }
    }
    os_frozen = 0;
    os_irq_restore(f || ok);
#elif defined(OS_ARMRV) && defined(OS_UEFI)
    /* nothing was lent: the cores are started for the first time */
    if (ok && __atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        os_irq_save();
        os_own_machine();
        os_irq_restore(1);
    } else if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        os_trap_fw_wrap = os_img_lo != os_img_hi;
    }
#elif defined(OS_UEFI_LA)
    if (ok && __atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        os_la_own();
    }
#else
    (void)ok;
#endif
}

/* Before the image returns to the firmware (main returned, or a crash's
 * Exit): every lent core back, and the firmware's interrupt gates as they
 * were: a gate left pointing into an unloaded image is a crash in the
 * firmware at its next interrupt. */
void os_thread_release_cores(void) {
#if defined(OS_UEFI_WRAP)
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE) || os_uefi_exited) {
        return;
    }
    uintptr_t      f    = os_irq_save();
    struct os_thr *self = os_self();
    /* to the boot core first, for good: it returns to the firmware from
     * there, and taking back the core it ran on would wait out the whole
     * second for a core that never leaves */
    self->pin += 1;
    if (os_this_core() != OS_BSP) {
        os_schedule(1, 0);
    }
    os_stop_others(self);
#if defined(OS_UEFI_X86)
    os_irq_restore(f);
    os_fw_take_back();
    f = os_irq_save();
    os_fw_unwrap();
    os_irq_restore(f);
#elif defined(OS_UEFI_LA)
    /* os_stop_others runs once: after a crash's stop it spared the owner's
     * core, which must go back now too. The image is unloaded once this
     * returns, so a core still running it means halting here instead. */
    os_stop_spare = os_this_core();
    if (os_stop_cores(os_stop_spare)) {
        os_halt();
    }
    os_irq_restore(f);
    os_la_unwrap();
#else
    os_trap_fw_wrap = 0; /* uefi_start.c then puts the firmware's vectors back */
    os_irq_restore(f);
#endif
#endif
}


/* --- the firmware gate (UEFI) ----------------------------------------------
 *
 *   Boot services belong to the boot core, and a thread's stack may be
 *   64 KiB while firmware calls are made for an application's stack: every
 *   firmware call of the runtime (uefi_rt.c: console, pages, Stall,
 *   ExitBootServices, the crash's Exit) goes through os_uefi_gate. It takes
 *   the gate's lock, pins the thread to the boot core (it waits in the
 *   pinned queue if it was elsewhere) and runs the call on a stack of
 *   128 KiB, the amount the UEFI specification gives a boot services
 *   caller, one call at a time. The main thread calls on its own stack, the
 *   firmware's. After ExitBootServices nothing is pinned. While a crash is
 *   reported the crash's owner takes no lock. On aarch64 x18 is set again
 *   after the call (the platform register). The firmware's own interrupts
 *   still run on the interrupted stack. */

/* The calling thread pinned to the boot core (d 1), and on it before this
 * returns, or let go again (d -1): firmware and BIOS calls run there. */
__attribute__((unused)) static void os_pin_boot(struct os_thr *self, int d) {
    uintptr_t f = os_irq_save();
    self->pin += d;
    if (d > 0 && os_this_core() != OS_BSP) {
        OS_COLD(os_schedule)(1, 0);
    }
    os_irq_restore(f);
}

#if defined(OS_UEFI)
static pthread_mutex_t os_fw_lock = PTHREAD_MUTEX_INITIALIZER;
static struct os_thr  *os_fw_holder; /* the thread that holds os_fw_lock */
extern void           *os_main_tp;

/* os_call_on_stack(fn, arg, top): fn(arg) with the stack pointer at `top`
 * (16-aligned), then back on the caller's stack. */
void os_call_on_stack(void (*fn)(void *), void *arg, void *top);
#if defined(__x86_64__)
__asm__(".text\n.globl os_call_on_stack\nos_call_on_stack:\n"
        "  pushq %rbp\n  movq %rsp, %rbp\n  movq %rcx, %rax\n  movq %rdx, %rcx\n"
        "  movq %r8, %rsp\n  subq $32, %rsp\n  call *%rax\n  movq %rbp, %rsp\n  popq %rbp\n  ret\n");
#elif defined(__i386__)
__asm__(".text\n.globl " OS_SYM(os_call_on_stack) "\n" OS_SYM(os_call_on_stack) ":\n"
        "  pushl %ebp\n  movl %esp, %ebp\n  movl 8(%ebp), %eax\n  movl 12(%ebp), %ecx\n"
        "  movl 16(%ebp), %esp\n  subl $12, %esp\n  pushl %ecx\n  call *%eax\n  movl %ebp, %esp\n  popl %ebp\n  ret\n");
#elif defined(__aarch64__)
__asm__(".text\n.globl os_call_on_stack\nos_call_on_stack:\n"
        "  stp x29, x30, [sp, #-16]!\n  mov x29, sp\n  mov x9, x0\n  mov x0, x1\n  mov sp, x2\n"
        "  blr x9\n  mov sp, x29\n  ldp x29, x30, [sp], #16\n  ret\n");
#elif defined(__riscv)
__asm__(".text\n.globl os_call_on_stack\nos_call_on_stack:\n"
        "  addi sp, sp, -16\n  sd ra, 8(sp)\n  sd s0, 0(sp)\n  mv s0, sp\n  mv t0, a0\n  mv a0, a1\n"
        "  mv sp, a2\n  jalr t0\n  mv sp, s0\n  ld ra, 8(sp)\n  ld s0, 0(sp)\n  addi sp, sp, 16\n  ret\n");
#elif defined(__loongarch__)
__asm__(".text\n.globl os_call_on_stack\nos_call_on_stack:\n"
        "  addi.d $sp, $sp, -16\n  st.d $ra, $sp, 8\n  st.d $fp, $sp, 0\n  move $fp, $sp\n  move $t0, $a0\n"
        "  move $a0, $a1\n  move $sp, $a2\n  jirl $ra, $t0, 0\n  move $sp, $fp\n  ld.d $ra, $sp, 8\n"
        "  ld.d $fp, $sp, 0\n  addi.d $sp, $sp, 16\n  jr $ra\n");
#endif

void os_uefi_gate(void (*fn)(void *), void *arg) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        fn(arg);
#if defined(__aarch64__)
        if (os_main_tp) {
            os_tls_set(os_main_tp);
        }
#endif
        return;
    }
    struct os_thr *self = os_self();
    /* every call takes the lock, main's too: main can be preempted between
     * two firmware calls of one operation, and no other thread's call may
     * run in that gap. The crash owner never waits for it: its holder may
     * be parked for good, and its frames on the gate's stack are dead. */
    int locks = !os_crash_mine() && os_fw_holder != self; /* a nested call holds it already */
    if (locks) {
        pthread_mutex_lock(&os_fw_lock);
        os_fw_holder = self;
    }
    int pin = !os_uefi_exited;
    if (pin) {
        os_pin_boot(self, 1);
    }
    if (self == &os_main_thr) {
        fn(arg);
    } else {
        os_call_on_stack(fn, arg, os_fw_stack + OS_FW_STACK);
    }
    if (pin) {
        os_pin_boot(self, -1);
    }
    if (locks) {
        os_fw_holder = 0;
        pthread_mutex_unlock(&os_fw_lock);
    }
#if defined(__aarch64__)
    os_tls_set(self->tp);
#endif
}
#endif

#if defined(OS_CODE16)
/* --- 16-bit code: BIOS calls ------------------------------------------------
 *
 *   Around every BIOS call (legacy.hh's bios_int): one call at a time, by a
 *   mutex, since the stub writes its vector into its own code and the BIOS
 *   is not reentrant; and on the boot core, the one its interrupts reach
 *   (the thread is pinned there for the call). The scheduler never switches
 *   inside the BIOS's code (os_irq16_common). The crash's owner takes no
 *   lock: the holder may be parked for good. */
static pthread_mutex_t os_bios_lock = PTHREAD_MUTEX_INITIALIZER;

static void os_bios_enter_run(void) {
    if (os_crash_mine()) {
        return;
    }
    pthread_mutex_lock(&os_bios_lock);
    os_pin_boot(os_self(), 1);
}

static void os_bios_leave_run(void) {
    if (os_crash_mine()) {
        return;
    }
    os_pin_boot(os_self(), -1);
    pthread_mutex_unlock(&os_bios_lock);
}

void os_bios_enter(void) {
    if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        OS_COLD(os_bios_enter_run)();
    }
}

/* StaticHeap's lock (rt/heap_lock.h): taken once a thread exists. An
 * allocation never straddles the first create, which is not made from one. */
void kairo_rt_heap_take(void) {
    if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        OS_COLD(kairo_rt_heap_take_run)();
    }
}

void kairo_rt_heap_give(void) {
    if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        OS_COLD(kairo_rt_heap_give_run)();
    }
}

void kairo_rt_heap_crash_keep(void) {
    if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        OS_COLD(kairo_rt_heap_crash_keep_run)();
    }
}

void os_bios_leave(void) {
    if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        OS_COLD(os_bios_leave_run)();
    }
}
#endif

/* --- the API sys::osthread and sys::sync call ---------------------------------- */

int os_thread_started(void) { return __atomic_load_n(&os_started, __ATOMIC_ACQUIRE); }

/* A crash by a thread that does not own the crash: it never runs again,
 * and writes nothing. 0: the caller halts the core for good, silently;
 * on a core UEFI's MP Services lent, the stop's NMI then takes the core
 * back to the firmware. It parks instead only on the core where the owner
 * finishes (its own, or the boot core under boot services), so the owner
 * gets that core back even when its handler yields or waits. Interrupts
 * are off (the crash gate). */
static int os_thread_crash_park_run(void) {
    struct os_core *c     = os_this_core();
    struct os_thr  *owner = 0;
    /* the owner names itself right after it took the crash */
    for (uint64_t t0 = os_counter(); !(owner = __atomic_load_n(&os_crash_thr, __ATOMIC_ACQUIRE));) {
        if (os_counter() - t0 >= os_hz / 10) {
            return 0;
        }
        os_pause();
    }
    struct os_core *finish = owner->core;
#if defined(OS_UEFI_X86) || defined(OS_UEFI_LA)
    if (!os_uefi_exited) {
        finish = OS_BSP;
    }
#endif
    if (finish != c) {
        return 0;
    }
    struct os_thr *cur = c->current;
    if (!cur || cur == c->idle || __atomic_load_n(&os_sl_core, __ATOMIC_RELAXED) == c) {
#if defined(OS_UEFI_X86)
        if (!os_uefi_exited) {
            /* the boot core, where the owner is on its way from a lent core:
             * interrupts on, for the stop vector that announces it */
            if (os_sl_core == c) {
                os_sl_unlock();
            }
            for (;;) {
                if (os_crash_due(c)) {
                    os_crash_take(c);
                }
                __asm__ volatile("sti; hlt; cli" ::: "memory");
            }
        }
#endif
        return 0;
    }
    cur->state = OS_BLOCKED; /* on nothing: no wake and no deadline reach it */
    for (;;) {
        OS_COLD(os_schedule)(0, 0);
    }
}

int os_thread_crash_park(void) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return 0;
    }
    return OS_COLD(os_thread_crash_park_run)();
}

size_t os_thread_min_stack(void) { return OS_STACK_MIN; }

/* Starts entry(arg) on a thread of its own; null when its memory cannot be
 * had (OutOfMemory). `stack` 0 is the default. */
void *os_thread_create(void (*entry)(void *), void *arg, size_t stack) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE) && !os_sched_start()) {
        return 0;
    }
    os_reap();
    if (stack == 0) {
        stack = OS_STACK_DEF;
    } else if (stack < OS_STACK_MIN) {
        stack = OS_STACK_MIN;
    }
    if (stack > SIZE_MAX - (OS_STACK_GRAIN - 1)) {
        return 0;
    }
    stack = os_round(stack, OS_STACK_GRAIN);
    /* Counted before the heap's room is reserved: a create that blocks in
     * the allocator between the two must not let another reserve for one
     * thread fewer than will wait. Room for every counted thread and main. */
    uint32_t live = __atomic_add_fetch(&os_live, 1, __ATOMIC_ACQ_REL);
    struct os_thr *t = 0;
    if (os_heap_reserve(live + 1)) {
        t = os_thr_alloc(stack);
        /* out of memory while a thread that ended (joined, maybe) is still
         * on its way off a core: its memory is coming back, so not yet */
        while (!t && __atomic_load_n(&os_dying, __ATOMIC_ACQUIRE)) {
            os_thread_yield();
            os_reap();
            t = os_thr_alloc(stack);
        }
    }
    if (!t) {
        __atomic_sub_fetch(&os_live, 1, __ATOMIC_ACQ_REL);
        return 0;
    }
    t->id    = __atomic_fetch_add(&os_next_id, 1, __ATOMIC_RELAXED);
    t->refs  = 2;
    t->entry = entry;
    t->arg   = arg;
    os_make_ready(t);
    return t;
}

void os_thread_join(void *h) {
    struct os_thr *t = (struct os_thr *)h;
    if (t == os_self()) {
        static const char msg[] = "sys::osthread: join failed: the thread is the caller, or was joined or detached already";
        kairo_rt_crash((const unsigned char *)msg, sizeof msg - 1);
    }
    while (__atomic_load_n(&t->done, __ATOMIC_ACQUIRE) == 0) {
        os_thread_wait(&t->done, 0, 0, 0);
    }
    os_unref(t);
    os_reap();
}

void os_thread_detach(void *h) {
    os_unref((struct os_thr *)h);
    os_reap();
}

uint64_t os_thread_id(void) { return os_self()->id; }

void os_thread_yield(void) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return;
    }
    uintptr_t f = os_irq_save();
    OS_COLD(os_schedule)(1, 0);
    os_irq_restore(f);
}

void os_thread_set_name(const unsigned char *name, size_t len) {
    struct os_thr *t = os_self();
    if (len > sizeof t->name - 1) {
        len = sizeof t->name - 1;
    }
    memcpy(t->name, name, len);
    t->name[len] = 0;
}

/* Returns no earlier than `ns` from now. */
static void os_thread_sleep_ns_run(uint64_t ns) {
    uint64_t now = os_counter(), t = os_ticks_for(ns);
    uint64_t dl  = t > UINT64_MAX - now ? UINT64_MAX : now + t;
    struct os_thr *self = os_self();
    for (;;) {
        now = os_counter();
        if (now >= dl) {
            return;
        }
        uint64_t hz   = os_hz;
        uint64_t left = (dl - now) / hz * 1000000000u + (dl - now) % hz * 1000000000u / hz + 1;
        os_thread_wait(&self->sleep_word, 0, left, dl != UINT64_MAX);
    }
}

/* 16-bit code before its first thread has no scheduler to sleep in and
 * returns at once; sys::time spins on the counter there. */
void os_thread_sleep_ns(uint64_t ns) {
#if defined(OS_CODE16)
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return;
    }
#endif
    OS_COLD(os_thread_sleep_ns_run)(ns);
}

/* The index of the core the caller runs on: 0 is the boot core. A thread
 * may be moved at any time, so it is a sample. */
uint32_t os_thread_core(void) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return 0;
    }
    uintptr_t f = os_irq_save();
    uint32_t  i = os_this_core()->index;
    os_irq_restore(f);
    return i;
}

/* How many cores run threads now. */
uint32_t os_thread_cores(void) {
    uint32_t n = 0;
    for (uint32_t i = 0; i < __atomic_load_n(&os_ncores, __ATOMIC_ACQUIRE); ++i) {
        n += __atomic_load_n(&os_cores[i].state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE;
    }
    return n ? n : 1;
}

/* main returned: every other thread stops. With no firmware every other
 * core halts, the timer stops and interrupts stay off for the halt; under
 * UEFI's boot services every lent core goes back and the firmware gets its
 * gates and its image back with interrupts as it lent them. */
static void os_thread_shutdown_run(void) {
#if defined(OS_UEFI)
    if (!os_uefi_exited) {
        os_thread_release_cores();
        return;
    }
#endif
#if defined(OS_CODE16)
    /* the program returns to the BIOS from the boot core */
    os_pin_boot(os_self(), 1);
#endif
    uintptr_t f = os_irq_save();
    OS_COLD(os_stop_others)(os_self());
#if defined(OS_UEFI_LA)
    os_la_timer_off();
#else
    OS_COLD(os_timer_stop)();
#endif
#if defined(OS_CODE16)
    os_irq_restore(f); /* the BIOS's vectors are back, and it needs its timer */
#else
    (void)f;
#endif
}

void os_thread_shutdown(void) {
    if (__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        OS_COLD(os_thread_shutdown_run)();
    }
}

#else /* no scheduler for this architecture yet: one thread */

int os_thread_wait(const uint32_t *addr, uint32_t expected, uint64_t timeout_ns, int has_timeout) {
    (void)addr;
    (void)expected;
    (void)timeout_ns;
    (void)has_timeout;
    return 1;
}

void os_thread_wake(const uint32_t *addr, int all) {
    (void)addr;
    (void)all;
}

void os_thread_yield(void) {}

uint64_t os_thread_clock_ms(void) { return 0; }

void os_thread_shutdown(void) {}

/* one thread: every firmware call is the main thread's */
void os_uefi_gate(void (*fn)(void *), void *arg) { fn(arg); }

/* no scheduler, so nothing reads the counter's rate */
void os_thread_keep_hz(void) {}

/* one thread: a crash is always the owner's */
int os_thread_crash_park(void) { return 0; }

void os_thread_crash_stop(void) {}
void os_thread_ebs_before(void) {}
void os_thread_ebs_after(int ok) { (void)ok; }
void os_thread_release_cores(void) {}

#endif /* OS_SCHED */


/* --- the main thread ----------------------------------------------------- */

extern int                           os_tls_live; /* nolibc_rt.c: read by the crash gate */
__attribute__((unused)) static void *os_fw_tp;    /* the firmware's value, put back on return */
void        *os_main_tp;

/* Whether the boot core runs with supervisor shadow stacks (IA32_S_CET's
 * SH_STK_EN, under CR4.CET): a thread's stack has no shadow stack, so the
 * first return after a switch would fault. Read once by os_thread_boot;
 * sys's create raises Unsupported on it, a state of this machine. */
static int os_shadow_stack;
int        os_thread_shadow_stack(void) { return os_shadow_stack; }

void os_thread_boot(void) {
    os_tls_image(&os_tls);
#if defined(OS_X86)
    uint32_t r[4];
    os_cpuid(0, 0, r);
    if (r[0] >= 7) {
        os_cpuid(7, 0, r);
        /* CET_SS, then CR4.CET: the MSR faults on a processor without it */
        os_shadow_stack = (r[2] & (1u << 7)) && (os_rd_cr4() & (1u << 23)) && (os_rdmsr(0x6A2) & 1);
    }
#endif
#if defined(__x86_64__) && defined(__ELF__)
    os_fw_tp = (void *)(uintptr_t)os_rdmsr(0xC0000100);
#elif defined(__x86_64__)
    os_fw_tp = (void *)(uintptr_t)os_rdmsr(0xC0000101);
#elif defined(OS_CODE16)
    /* nothing to keep: no firmware runs after the program */
#elif defined(__i386__)
    if (!os_tls_seg_init()) {
        os_thr_die("kairo: thread-local storage: the GDT cannot be extended");
    }
#elif defined(__aarch64__) && defined(__ELF__)
    __asm__ volatile("mrs %0, tpidr_el0" : "=r"(os_fw_tp));
#elif defined(__aarch64__)
    __asm__ volatile("mov %0, x18" : "=r"(os_fw_tp));
#elif defined(__riscv)
    __asm__ volatile("mv %0, tp" : "=r"(os_fw_tp));
#elif defined(__loongarch__)
    __asm__ volatile("move %0, $tp" : "=r"(os_fw_tp));
#endif
    unsigned char *mem = kairo_static_heap_alloc(os_tls_block_size(), os_tls_block_align());
    if (!mem) {
        os_thr_die("kairo: out of memory for the main thread's thread-local storage");
    }
#if defined(OS_CODE16)
    static uintptr_t os_main_stub[4] __attribute__((aligned(16)));
    os_main_stub[0] = (uintptr_t)os_tls_block_init(mem);
    os_main_tp      = os_main_stub;
#else
    os_main_tp = os_tls_block_init(mem);
#endif
#if defined(OS_SCHED) && !defined(OS_CODE16)
    os_main_thr_attach();
#endif
    os_tls_set(os_main_tp);
    __atomic_store_n(&os_tls_live, 1, __ATOMIC_RELEASE);
}

/* Once, and only after os_thread_boot: the crash's exit to firmware calls
 * it too, also in an image whose own entry skipped the start code. */
void os_thread_boot_undo(void) {
    if (!__atomic_exchange_n(&os_tls_live, 0, __ATOMIC_ACQ_REL)) {
        return;
    }
#if defined(__x86_64__) && defined(__ELF__)
    os_wrmsr(0xC0000100, (uintptr_t)os_fw_tp);
#elif defined(__x86_64__)
    os_wrmsr(0xC0000101, (uintptr_t)os_fw_tp);
#elif defined(OS_CODE16)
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

#if defined(OS_CODE16)
#pragma clang attribute pop
#endif
