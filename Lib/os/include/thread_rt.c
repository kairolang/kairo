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

unsigned char *kairo_static_heap_alloc(size_t size, size_t align);
void          *mi_malloc(size_t size);
void           mi_free(void *p);
__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len);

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

#if defined(__i386__)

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
 *     [canary 64 B][stack][struct os_thr][vector area][TLS block]
 *   The canary is checked at every switch away from the thread and when it
 *   ends; a damaged one stops the program with "stack overflow".
 * ------------------------------------------------------------------------- */

#if defined(__x86_64__) || defined(__i386__) || defined(__aarch64__) || defined(__riscv)
#define OS_SCHED 1
#endif

/* The tier: UEFI firmware (the driver defines __UEFI__ on every UEFI arch,
 * the ELF-linked ones included), x86 with no firmware (a BIOS or none), or
 * QEMU's virt board (aarch64 and riscv64 with no OS), which has no firmware
 * and no timer of the scheduler's. OS_X86 has the cores beyond the boot
 * core; everywhere else the scheduler runs on one core. */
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

void *mi_malloc_aligned(size_t size, size_t alignment);
void *mi_zalloc_aligned(size_t size, size_t alignment);
void  mi_thread_done(void);
void  os_rt_say(const unsigned char *msg, size_t len);
int   os_crash_mine(void);
int   os_crash_active(void);
#if defined(OS_UEFI)
int        os_uefi_stall(size_t us);
extern int os_uefi_exited;
#endif
#if defined(OS_X86)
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
int       os_uefi_tpl_low(void);
#endif

enum { OS_READY, OS_RUNNING, OS_BLOCKED, OS_DEAD };
enum { OS_CORE_OFFLINE, OS_CORE_STARTING, OS_CORE_ONLINE, OS_CORE_STOPPED, OS_CORE_FIRMWARE, OS_CORE_FAILED };

#if defined(OS_UEFI)
/* the firmware gate's stack (below): what UEFI gives an application */
#define OS_FW_STACK 131072u
__attribute__((unused)) static unsigned char *os_fw_stack;
#endif

#ifndef KAIRO_MAX_CORES
#define KAIRO_MAX_CORES 256
#endif
#define OS_MAX_CORES   KAIRO_MAX_CORES
#define OS_QUANTUM     10       /* ticks of 1 ms */
#define OS_STACK_DEF   131072u  /* stack_size 0 */
#define OS_STACK_MIN   65536u
#define OS_IDLE_STACK  32768u
#define OS_BOOT_STACK  16384u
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
#endif
}

__attribute__((noreturn)) static void os_halt_forever(void) {
    for (;;) {
#if defined(__x86_64__) || defined(__i386__)
        __asm__ volatile("cli; hlt" ::: "memory");
#elif defined(__aarch64__) || defined(__riscv)
        __asm__ volatile("wfi" ::: "memory");
#endif
    }
}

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

uint64_t os_thread_clock_ms(void) {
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
        "  popl %edi\n  popl %esi\n  popl %ebx\n  popl %ebp\n  ret\n"
        ".globl " OS_SYM(os_thr_entry) "\n" OS_SYM(os_thr_entry) ":\n"
        "  andl $-16, %esp\n  call " OS_SYM(os_thread_start) "\n  ud2\n");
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
#endif

/* A new thread's first frame at the top of its stack (`top` 16-aligned):
 * os_ctx_switch pops it and returns into os_thr_entry, with the stack as
 * after a call. */
static void *os_frame_new(unsigned char *top) {
#if defined(__x86_64__) || defined(__i386__)
    uintptr_t *f = (uintptr_t *)top - OS_FRAME_WORDS - 1;
    /* x86_64: 16-aligned at the frame's start, so os_thr_entry starts as a
     * function does, 8 off; i686 aligns for itself */
    if (((uintptr_t)f & 15) != 0) {
        f = (uintptr_t *)((uintptr_t)f & ~(uintptr_t)15);
    }
    memset(f, 0, OS_FRAME_WORDS * sizeof(uintptr_t));
    f[OS_FRAME_WORDS] = (uintptr_t)os_thr_entry;
    return f;
#elif defined(__aarch64__)
    uint64_t *f = (uint64_t *)top - OS_FRAME_WORDS;
    memset(f, 0, OS_FRAME_WORDS * 8);
    f[11] = (uint64_t)(uintptr_t)os_thr_entry; /* lr */
    uint64_t fpcr;
    __asm__ volatile("mrs %0, fpcr" : "=r"(fpcr));
    f[20] = fpcr; /* the creator's rounding and traps */
    return f;
#elif defined(__riscv)
    uint64_t *f = (uint64_t *)top - OS_FRAME_WORDS;
    memset(f, 0, OS_FRAME_WORDS * 8);
    f[0] = (uint64_t)(uintptr_t)os_thr_entry; /* ra */
#if defined(__riscv_flen) && __riscv_flen >= 64
    uint64_t fcsr;
    __asm__ volatile("frcsr %0" : "=r"(fcsr));
    f[25] = fcsr & 0xE0; /* the creator's rounding mode, no flags raised */
#endif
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

struct os_core {
    struct os_thr *current;
    struct os_thr *idle;
    os_spin       *unlock[2]; /* released by the context that runs next */
    struct os_thr *dead;      /* the thread that switched away for the last time */
    uint32_t       index;
    uint32_t       hwid;      /* APIC id */
    uint32_t       state;     /* OS_CORE_* */
    uint32_t       recall;    /* UEFI: asked back to the firmware */
    uint32_t       ticks;     /* its timer runs, so a halt ends */
    uint32_t       in_tail;   /* inside the firmware interrupt wrapper's TPL test */
    volatile uint32_t spins;  /* spinlocks it holds or is taking (os_spin_lock) */
    void          *fw_sp;     /* UEFI: the lent core's firmware context */
#if defined(OS_X86)
    unsigned char *gdt;       /* its copy of the boot core's GDT */
    uint16_t       gdt_limit, tss_sel;
    unsigned char *boot_top;  /* the stack the trampoline gives it */
    void          *fw_vec;    /* the firmware context's vector state */
    void          *event;     /* UEFI: StartupThisAP's */
    uintptr_t      mp_number; /* UEFI: its processor number */
    struct os_thr *handoff;   /* UEFI: a crash's owner, for the boot core to run on */
    struct os_fw_state fw;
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

/* --- canaries ------------------------------------------------------------ */

static uintptr_t os_canary_word(unsigned char *lo, unsigned int i) {
    return (uintptr_t)0x9E3779B97F4A7C15ull ^ (uintptr_t)(lo + i * OS_W);
}

static void os_canary_set(unsigned char *lo) {
    for (unsigned int i = 0; i < OS_CANARY / OS_W; ++i) {
        ((uintptr_t *)lo)[i] = os_canary_word(lo, i);
    }
}

__attribute__((noreturn, cold)) static void os_overflow(struct os_thr *t) {
    char           msg[64] = "kairo: stack overflow on thread ";
    size_t         n       = strlen(msg);
    char           digits[24];
    int            d = 0;
    uint64_t       v = t->id;
    do {
        digits[d++] = (char)('0' + v % 10);
        v /= 10;
    } while (v);
    while (d) {
        msg[n++] = digits[--d];
    }
    kairo_rt_crash((const unsigned char *)msg, n);
}

/* Not while any crash is under way: a thread that lost the crash parks
 * through the scheduler with the canary it may have damaged itself. */
static void os_canary_check(struct os_thr *t) {
    if (!t->stack_lo || os_crash_active()) {
        return; /* the main thread runs on the boot stack */
    }
    for (unsigned int i = 0; i < OS_CANARY / OS_W; ++i) {
        if (((uintptr_t *)t->stack_lo)[i] != os_canary_word(t->stack_lo, i)) {
            os_overflow(t);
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

static void os_unref(struct os_thr *t) {
    if (__atomic_sub_fetch(&t->refs, 1, __ATOMIC_ACQ_REL) == 0) {
        __atomic_sub_fetch(&os_live, 1, __ATOMIC_RELAXED);
        mi_free(t->block);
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

int os_thread_wait(const uint32_t *addr, uint32_t expected, uint64_t timeout_ns, int has_timeout) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return 1; /* nothing else can change the word: the caller reads it again */
    }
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

void os_thread_wake(const uint32_t *addr, int all) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return;
    }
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
            /* its last reference: the block is freed in thread context */
            __atomic_add_fetch(&t->refs, 1, __ATOMIC_RELAXED);
            os_sl_lock();
            t->next      = os_reap_list;
            os_reap_list = t;
            os_sl_unlock();
        }
    }
}

/* --- x86: the local APIC, interrupts and the timer ----------------------- */

#if defined(OS_X86)

#define OS_VEC_PIT     0x20 /* IRQ 0 after the 8259s are moved */
#define OS_VEC_TICK    0x40
#define OS_VEC_RESCHED 0x41
#define OS_VEC_STOP    0x42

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

void os_irq_0x20(void);
void os_irq_0x40(void);
void os_irq_0x41(void);
void os_irq_0x42(void);
void os_irq_spurious(void);
void os_irq_nmi(void);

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
        os_lapic_write(0x380, per_ms);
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

/* x86_rt.c's IDT filled for the cores the scheduler owns: the fault stubs
 * on IST 1, the scheduler's interrupts and every stray vector the 8259s or
 * the APIC may raise on IST 2, NMI on IST 3. */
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
    os_core_load_tables(c);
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

static struct os_thr *os_thr_alloc(size_t stack);
static void           os_idle_main_fn(void *unused);
void                  os_ap_main(uintptr_t slot);

/* A record for the core with APIC id `hwid`: its idle thread, its tables
 * and the stack the trampoline gives it. 0 when memory runs out or the
 * table is full: the core is left out, and the others run without it. */
static struct os_core *os_core_new(uint32_t hwid) {
    if (os_ncores >= OS_MAX_CORES) {
        return 0;
    }
    struct os_core *c = &os_cores[os_ncores];
    memset(c, 0, sizeof *c);
    c->index = os_ncores;
    c->hwid  = hwid;
    c->state = OS_CORE_OFFLINE;
    struct os_thr *idle = os_thr_alloc(OS_IDLE_STACK);
    unsigned char *boot = (unsigned char *)mi_malloc_aligned(OS_BOOT_STACK, 16);
    if (!idle || !boot || !os_core_tables(c)) {
        if (idle) {
            mi_free(idle->block);
        }
        mi_free(boot);
        return 0;
    }
#if defined(OS_UEFI_X86)
    c->fw_vec = mi_zalloc_aligned(os_vec_size ? os_vec_size : 64, 64);
    if (!c->fw_vec) {
        mi_free(idle->block);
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
    c->boot_top  = boot + OS_BOOT_STACK;
    __atomic_store_n(&os_ncores, os_ncores + 1, __ATOMIC_RELEASE);
    return c;
}

/* The cores the firmware's tables list besides this one: the MADT's
 * enabled local APIC and x2APIC entries, else the MP table's enabled
 * processors (its default configurations are two cores, ids 0 and 1).
 * Ids are de-duplicated; an entry shorter than 2 bytes or past the table
 * ends the walk. */
static int os_mp_sum(const unsigned char *p, size_t n) {
    unsigned char s = 0;
    for (size_t i = 0; i < n; ++i) {
        s = (unsigned char)(s + p[i]);
    }
    return s == 0;
}

static const unsigned char *os_mp_float_in(uintptr_t lo, uintptr_t hi) {
    for (uintptr_t a = lo; a + 16 <= hi; a += 16) {
        const unsigned char *p = (const unsigned char *)a;
        if (!memcmp(p, "_MP_", 4) && os_mp_sum(p, 16)) {
            return p;
        }
    }
    return 0;
}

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
static int os_cores_listed(uint32_t *ids, int max, uint32_t self) {
    int                  n = 0;
    const unsigned char *m = os_acpi_table("APIC");
    if (m) {
        uint32_t len = os_ld32(m + 4);
        for (uint32_t at = 44; at + 2 <= len;) {
            uint32_t type = m[at], l = m[at + 1];
            if (l < 2 || at + l > len) {
                break;
            }
            if (type == 0 && l >= 8 && m[at + 3] != 0xFF && (os_ld32(m + at + 4) & 1)) {
                n = os_list_add(ids, n, max, m[at + 3], self);
            } else if (type == 9 && l >= 16 && (os_ld32(m + at + 8) & 1)) {
                n = os_list_add(ids, n, max, os_ld32(m + at + 4), self);
            }
            at += l;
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
    uintptr_t cap = (4096 - OS_AP_OFF(os_apd_stacks)) / 4;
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
    uint32_t *stacks = (uint32_t *)(p + OS_AP_OFF(os_apd_stacks));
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
#if defined(OS_BARE_X86)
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
        os_halt_forever();
    }
    uint32_t want = OS_CORE_STARTING;
    if (!__atomic_compare_exchange_n(&c->state, &want, OS_CORE_ONLINE, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        os_halt_forever();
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
}

static void os_timer_stop(void) {
    if (os_have_lapic) {
        os_lapic_write(0x320, 1u << 16);
    }
    os_outb(0x21, 0xFF);
}

#if defined(OS_BARE_X86)
/* Bring-up on a machine with no firmware left: the cores the tables list,
 * the boot core's own tables and timer, then the others by INIT-SIPI. The
 * trampoline page is 0x8000, or 0x70000 where the image covers 0x8000. */
extern char _end[] __attribute__((weak));
static void os_smp_bare_start(void) {
    os_bsp_snapshot();
    int lapic = os_lapic_mode();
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
        uintptr_t img = (uintptr_t)os_ap_blob, a = 0x8000;
        if (img < 0x9000 && (uintptr_t)_end > 0x8000) {
            a = 0x70000;
        }
        os_start_aps(a);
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

/* The boot core's switch after an interrupt of the firmware's (or the
 * scheduler's wake-up), taken only at a safe point: the
 * interrupted instruction is the image's, the firmware is at
 * TPL_APPLICATION, and no transition holds the core. A nested interrupt
 * during the TPL test (RestoreTPL enables interrupts) switches nothing. */
static void os_fw_tail(struct os_core *c, uintptr_t *frame, int forced) {
#if defined(__x86_64__)
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE) || os_frozen || c->in_tail || os_uefi_exited) {
        return;
    }
    if (frame[OS_FRAME_RIP] - (uintptr_t)__ImageBase >= os_image_size) {
        return;
    }
    c->in_tail = 1;
    int low    = os_uefi_tpl_low();
    __asm__ volatile("cli" ::: "memory");
    c->in_tail = 0;
    if (!low) {
        return;
    }
    if (os_crash_due(c)) {
        os_crash_take(c);
    }
    os_timeouts();
    struct os_thr *cur = c->current;
    int stop = __atomic_load_n(&os_stopping, __ATOMIC_ACQUIRE) && cur != os_stop_keep;
    if (cur == c->idle || (!os_work_for(c) && !stop)) {
        return;
    }
    if (forced || stop || os_counter() - cur->slice_t0 >= os_hz / 100) {
        os_schedule(1, 0);
    }
#else
    (void)c;
    (void)frame;
    (void)forced;
#endif
}

static uint32_t  os_mp_ids[OS_MAX_CORES];
static int       os_mp_n;    /* os_mp_ids listed before ExitBootServices with no scheduler yet */
static uintptr_t os_ap_page; /* the trampoline page, kept from before ExitBootServices */

/* The phase the scheduler owns after ExitBootServices: the firmware's
 * gates put back, the boot core's own tables and timer, every other core
 * by INIT-SIPI from the page taken before the exit. For a scheduler that
 * ran through the exit and one started after it. Interrupts off. */
static void os_own_phase(void) {
    os_fw_unwrap();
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

/* --- x86: the tick and the interrupt dispatch --------------------------------- */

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

__attribute__((used)) void os_irq(uintptr_t vec, uintptr_t *frame) {
    struct os_core *c = os_this_core();
#if defined(OS_UEFI_X86)
    if (vec >= 0x100) {
        os_fw_tail(c, frame, 0);
        return;
    }
#else
    (void)frame;
#endif
    if (vec == OS_VEC_PIT) {
        os_outb(0x20, 0x20); /* the 8259's end of interrupt */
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
            os_fw_tail(c, frame, 1);
            return;
        }
#endif
        if (c->current != c->idle) {
            os_schedule(1, 0);
        }
    }
}

#else /* not x86: one core */

static void os_send_resched(struct os_core *c) { (void)c; }

#endif /* OS_X86 */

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
    __atomic_store_n(&c->state, OS_CORE_STOPPED, __ATOMIC_RELEASE);
    os_halt_forever();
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
 * the stop vector it takes announces the owner (os_core_loop). `keep` runs
 * on. Interrupts off. */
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
#if defined(OS_X86)
    uint32_t first = 0;
#if defined(OS_UEFI_X86)
    first = os_uefi_exited ? 0 : 1;
#endif
    for (uint32_t i = first; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        if (c != me && __atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE) {
            os_ipi(c->hwid, OS_VEC_STOP);
        }
    }
    uint64_t t0 = os_counter();
    for (uint32_t i = first; i < os_ncores; ++i) {
        struct os_core *c = &os_cores[i];
        if (c == me) {
            continue;
        }
        while (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE && os_counter() - t0 < os_hz / 100) {
            os_pause();
        }
        if (__atomic_load_n(&c->state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE) {
            os_ipi(c->hwid, 0x400); /* NMI */
        }
    }
#endif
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
void os_thread_crash_stop(void) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return;
    }
    struct os_thr *self = os_self();
    __atomic_store_n(&os_crash_thr, self, __ATOMIC_RELEASE);
    os_stop_others(self);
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
#elif defined(OS_UEFI_X86)
            int wakes = c->ticks || (c == OS_BSP && !os_uefi_exited);
#elif defined(OS_UEFI)
            /* the firmware's timer wakes a halt only while boot services
             * are up; after ExitBootServices no interrupt comes, and the
             * deadlines are polled */
            int wakes = !os_uefi_exited;
#else
            int wakes = 0; /* the virt board: no interrupt would end a halt */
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

/* One block for a thread: canary, stack, record, vector area, TLS. */
static struct os_thr *os_thr_alloc(size_t stack) {
    size_t rec = os_round(sizeof(struct os_thr), 64);
#if defined(OS_X86)
    size_t vec = os_round(os_vec_size, 64);
#else
    size_t vec = 0;
#endif
    size_t tls = os_round(os_tls_block_size(), 64) + os_tls_block_align();
    size_t total;
    if (__builtin_add_overflow(OS_CANARY, stack, &total) || __builtin_add_overflow(total, rec + vec, &total)
        || __builtin_add_overflow(total, tls, &total)) {
        return 0;
    }
    unsigned char *b = (unsigned char *)mi_malloc_aligned(total, 4096);
    if (!b) {
        return 0;
    }
    struct os_thr *t = (struct os_thr *)(b + OS_CANARY + stack);
    memset(t, 0, sizeof *t);
    t->block    = b;
    t->stack_lo = b;
    t->stack_hi = (unsigned char *)t;
    t->heap_idx = ~0u;
#if defined(OS_X86)
    t->vec = (unsigned char *)t + rec;
    os_vec_new(t->vec);
#endif
    unsigned char *tb = (unsigned char *)os_round((uintptr_t)t + rec + vec, os_tls_block_align());
    t->tp             = os_tls_block_init(tb);
    *os_self_slot(t->tp) = t;
    os_canary_set(b);
    t->sp = os_frame_new((unsigned char *)((uintptr_t)t & ~(uintptr_t)15));
    return t;
}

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
        return;
    }
    os_frozen = 1;
    os_fw_take_back();
    if (os_ncores > 1 && !os_ap_page) {
        os_ap_page = os_uefi_low_page();
    }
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
#else
    (void)ok;
#endif
}

/* Before the image returns to the firmware (main returned, or a crash's
 * Exit): every lent core back, and the firmware's interrupt gates as they
 * were: a gate left pointing into an unloaded image is a crash in the
 * firmware at its next interrupt. */
void os_thread_release_cores(void) {
#if defined(OS_UEFI_X86)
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
    os_irq_restore(f);
    os_fw_take_back();
    f = os_irq_save();
    os_fw_unwrap();
    os_irq_restore(f);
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
        uintptr_t f = os_irq_save();
        self->pin += 1;
        if (os_this_core() != OS_BSP) {
            os_schedule(1, 0);
        }
        os_irq_restore(f);
    }
    if (self == &os_main_thr) {
        fn(arg);
    } else {
        os_call_on_stack(fn, arg, os_fw_stack + OS_FW_STACK);
    }
    if (pin) {
        uintptr_t f = os_irq_save();
        self->pin -= 1;
        os_irq_restore(f);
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

/* --- the API sys::osthread and sys::sync call ---------------------------------- */

int os_thread_started(void) { return __atomic_load_n(&os_started, __ATOMIC_ACQUIRE); }

/* A crash by a thread that does not own the crash: it never runs again,
 * and writes nothing. 0: the caller halts the core for good, silently;
 * on a core UEFI's MP Services lent, the stop's NMI then takes the core
 * back to the firmware. It parks instead only on the core where the owner
 * finishes (its own, or the boot core under boot services), so the owner
 * gets that core back even when its handler yields or waits. Interrupts
 * are off (the crash gate). */
int os_thread_crash_park(void) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return 0;
    }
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
#if defined(OS_UEFI_X86)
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
        os_schedule(0, 0);
    }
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
    if (stack > SIZE_MAX - 4095) {
        return 0;
    }
    stack = os_round(stack, 4096);
    /* Counted before the heap's room is reserved: a create that blocks in
     * the allocator between the two must not let another reserve for one
     * thread fewer than will wait. Room for every counted thread and main. */
    uint32_t live = __atomic_add_fetch(&os_live, 1, __ATOMIC_ACQ_REL);
    struct os_thr *t = 0;
    if (os_heap_reserve(live + 1)) {
        t = os_thr_alloc(stack);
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
    os_schedule(1, 0);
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
void os_thread_sleep_ns(uint64_t ns) {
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
void os_thread_shutdown(void) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return;
    }
#if defined(OS_UEFI)
    if (!os_uefi_exited) {
        os_thread_release_cores();
        return;
    }
#endif
    os_irq_save();
    os_stop_others(os_self());
#if defined(OS_X86)
    os_timer_stop();
#endif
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
    os_main_tp = os_tls_block_init(mem);
#if defined(OS_SCHED)
    os_main_thr.tp           = os_main_tp;
    *os_self_slot(os_main_tp) = &os_main_thr;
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
