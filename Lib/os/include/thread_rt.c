/* --- The Kairo Project ------------------- Lib/os/include/thread_rt.c --- *
 *
 *   Threads on a target with no OS (UEFI, x86 with no OS): thread-local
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
    t->align  = (size_t)(uintptr_t)__kairo_tls_align;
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
    uintptr_t tp   = os_round((uintptr_t)mem + 2 * OS_W, os_tls.align);
    uintptr_t copy = tp + os_tls.mis;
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
    os_tls_gdt[os_tls_sel / 8] = os_data_desc((uint32_t)(uintptr_t)tp);
    os_tls_seg_load(os_tls_sel);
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
 *   M threads over the boot core: one ready queue (FIFO), a table of
 *   waiters keyed by address (sys::sync's wait and wake), a heap of
 *   deadlines, and on x86 with no firmware a 1 kHz timer that preempts a
 *   thread after a 10 ms quantum. Under UEFI the firmware keeps the timer, so
 *   a thread runs until it waits, sleeps, yields or ends.
 *
 *   Locks nest in one order: a bucket's lock, then the timer heap's, then
 *   the scheduler's (SL). All three are spinlocks held with interrupts off,
 *   and SL is held across a switch and released by the context that runs
 *   next (os_finish_switch), so a thread is never resumed before its
 *   registers are saved. Nothing that holds one allocates, and an
 *   interrupt handler never allocates, waits or frees: a dead thread's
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

void *mi_malloc_aligned(size_t size, size_t alignment);
void *mi_zalloc_aligned(size_t size, size_t alignment);
void  mi_thread_done(void);
void  os_rt_say(const unsigned char *msg, size_t len);
#if !defined(__ELF__) || !(defined(__x86_64__) || defined(__i386__))
int        os_uefi_stall(size_t us);
extern int os_uefi_exited;
#endif
#if defined(__x86_64__) || defined(__i386__)
int os_x86_irq_gate(unsigned int vec, void (*fn)(void));
#endif

enum { OS_READY, OS_RUNNING, OS_BLOCKED, OS_DEAD };

#if !defined(__ELF__) || !(defined(__x86_64__) || defined(__i386__))
/* the firmware gate's stack (below): what UEFI gives an application */
#define OS_FW_STACK 131072u
__attribute__((unused)) static unsigned char *os_fw_stack;
#endif

#define OS_QUANTUM     10       /* ticks of 1 ms */
#define OS_STACK_DEF   131072u  /* O8 */
#define OS_STACK_MIN   65536u
#define OS_IDLE_STACK  32768u
#define OS_CANARY      64u
#define OS_BUCKETS     64u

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
    uint64_t           deadline;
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

/* --- spinlocks ----------------------------------------------------------- */

typedef struct {
    uint32_t v;
} os_spin;

static void os_spin_lock(os_spin *l) {
    while (__atomic_exchange_n(&l->v, 1, __ATOMIC_ACQUIRE)) {
        while (__atomic_load_n(&l->v, __ATOMIC_RELAXED)) {
            os_pause();
        }
    }
}

static void os_spin_unlock(os_spin *l) { __atomic_store_n(&l->v, 0, __ATOMIC_RELEASE); }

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

#if defined(__ELF__) && (defined(__x86_64__) || defined(__i386__))
#define OS_BARE_X86 1
#endif

#if defined(__x86_64__) || defined(__i386__)
static inline void os_outb(uint16_t port, uint8_t v) { __asm__ volatile("outb %0, %1" ::"a"(v), "Nd"(port)); }
static inline uint8_t os_inb(uint16_t port) {
    uint8_t v;
    __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

/* Starts PIT channel 2 counting `count` input clocks (1193182 Hz) down in
 * mode 0; os_pit2_done says when its output went high, which is N + 1
 * clocks after the load, so the wait is never short. 0 when no 8254
 * answers: its output is low right after a load, and a missing one reads
 * as all ones. */
static int os_pit2_start(uint16_t count) {
    if (os_inb(0x61) == 0xFF) {
        return 0;
    }
    os_outb(0x61, (uint8_t)((os_inb(0x61) & ~0x02) | 0x01)); /* gate on, speaker off */
    os_outb(0x43, 0xB0);                                      /* channel 2, both bytes, mode 0 */
    os_outb(0x42, (uint8_t)count);
    os_outb(0x42, (uint8_t)(count >> 8));
    return (os_inb(0x61) & 0x20) == 0;
}
static int os_pit2_done(void) { return (os_inb(0x61) & 0x20) != 0; }

/* Every wait on a timer below gives up after this many counter ticks: over
 * 0.4 s at 10 GHz for a 10 ms window, so a timer that is there but does
 * not count (an 8254 whose clock the chipset gates) costs a delay, never a
 * hang. */
#define OS_TIMER_BOUND (1ull << 32)

/* The counter over 10 ms of PIT channel 2; 0 without one that counts. */
static uint64_t os_hz_pit(void) {
    uintptr_t f = os_irq_save();
    uint64_t  hz = 0;
    if (os_pit2_start(11932)) {
        uint64_t t0 = os_counter(), t1;
        while (!os_pit2_done() && (t1 = os_counter()) - t0 < OS_TIMER_BOUND) {
        }
        t1 = os_counter();
        if (os_pit2_done()) {
            hz = (t1 - t0) * 1193182 / 11932;
        }
    }
    os_irq_restore(f);
    return hz;
}

#if defined(OS_BARE_X86)
/* ACPI's tables, read where firmware left them: the root pointer in the
 * first KiB of the EBDA or in 0xE0000 to 0xFFFFF (ACPI 5.2.5.1), on a
 * machine that runs with low memory mapped one to one. */
static int os_acpi_sum(const unsigned char *p, size_t n) {
    unsigned char c = 0;
    for (size_t i = 0; i < n; ++i) {
        c = (unsigned char)(c + p[i]);
    }
    return c == 0;
}

static const unsigned char *os_acpi_rsdp_in(uintptr_t lo, uintptr_t hi) {
    for (uintptr_t a = lo; a + 20 <= hi; a += 16) {
        const unsigned char *p = (const unsigned char *)a;
        if (!memcmp(p, "RSD PTR ", 8) && os_acpi_sum(p, 20)) {
            return p;
        }
    }
    return 0;
}

static uint32_t os_ld32(const unsigned char *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t os_ld64(const unsigned char *p) { uint64_t v; memcpy(&v, p, 8); return v; }

/* The table with signature `sig`, through the XSDT where there is one; 0
 * when there is none or it lies beyond what a pointer reaches. */
static const unsigned char *os_acpi_table(const char *sig) {
    uintptr_t                 ebda = (uintptr_t)(*(volatile uint16_t *)0x40E) << 4;
    const unsigned char      *rsdp = ebda >= 0x80000 && ebda < 0xA0000 ? os_acpi_rsdp_in(ebda, ebda + 1024) : 0;
    if (!rsdp) {
        rsdp = os_acpi_rsdp_in(0xE0000, 0x100000);
    }
    if (!rsdp) {
        return 0;
    }
    int      x    = rsdp[15] >= 2 && os_ld32(rsdp + 20) >= 36 && os_ld64(rsdp + 24) != 0;
    uint64_t root = x ? os_ld64(rsdp + 24) : os_ld32(rsdp + 16);
    if (!root || root > (uintptr_t)-1) {
        return 0;
    }
    const unsigned char *t   = (const unsigned char *)(uintptr_t)root;
    uint32_t             len = os_ld32(t + 4), w = x ? 8 : 4;
    for (uint32_t at = 36; at + w <= len; at += w) {
        uint64_t e = x ? os_ld64(t + at) : os_ld32(t + at);
        if (!e || e > (uintptr_t)-1) {
            continue;
        }
        const unsigned char *h = (const unsigned char *)(uintptr_t)e;
        if (!memcmp(h, sig, 4) && os_acpi_sum(h, os_ld32(h + 4))) {
            return h;
        }
    }
    return 0;
}

/* The counter over 10 ms of the HPET's main counter; 0 without one. */
static uint64_t os_hz_hpet(void) {
    const unsigned char *t = os_acpi_table("HPET");
    if (!t || os_ld32(t + 4) < 56 || t[40] != 0) { /* base in system memory */
        return 0;
    }
    uint64_t base = os_ld64(t + 44);
    if (!base || base > (uintptr_t)-1) {
        return 0;
    }
    volatile uint32_t *h      = (volatile uint32_t *)(uintptr_t)base;
    uint32_t           period = h[1]; /* femtoseconds per tick, at most 100 ns */
    if (!period || period > 100000000u) {
        return 0;
    }
    h[4] |= 1u; /* ENABLE_CNF: the main counter runs */
    uint32_t ticks = (uint32_t)(10000000000000ull / period);
    uint32_t c0    = h[60];
    uint64_t t0    = os_counter(), t1;
    uint32_t n;
    while ((n = h[60] - c0) < ticks) {
        if (os_counter() - t0 >= OS_TIMER_BOUND) {
            return 0;
        }
    }
    t1 = os_counter();
    /* (t1 - t0) ticks in n * period fs; in us that is n * period / 1e9 */
    uint64_t us = (uint64_t)n * period / 1000000000u;
    return us ? (t1 - t0) * 1000000 / us : 0;
}

/* The counter over 10 ms of the ACPI power-management timer (3579545 Hz,
 * 24 or 32 bits wide, FADT); 0 without one. */
static uint64_t os_hz_pmtimer(void) {
    const unsigned char *f = os_acpi_table("FACP");
    if (!f) {
        return 0;
    }
    uint32_t len  = os_ld32(f + 4);
    uint64_t port = len >= 80 ? os_ld32(f + 76) : 0;
    if (len >= 220 && f[208] == 1 && os_ld64(f + 212)) { /* X_PM_TMR_BLK in I/O space */
        port = os_ld64(f + 212);
    }
    if (!port || port > 0xFFFF) {
        return 0;
    }
    uint32_t mask = len >= 116 && (os_ld32(f + 112) & (1u << 8)) ? 0xFFFFFFFFu : 0xFFFFFFu;
    uint32_t c0   = 0, n = 0;
    __asm__ volatile("inl %1, %0" : "=a"(c0) : "Nd"((uint16_t)port));
    uint64_t t0 = os_counter(), t1;
    while (n < 35795) {
        uint32_t c;
        __asm__ volatile("inl %1, %0" : "=a"(c) : "Nd"((uint16_t)port));
        n = (c - c0) & mask;
        if (os_counter() - t0 >= OS_TIMER_BOUND) {
            return 0;
        }
    }
    t1 = os_counter();
    return (t1 - t0) * 3579545 / n;
}
#endif
#endif

#if defined(__x86_64__) || defined(__i386__)
static void os_cpuid(uint32_t leaf, uint32_t sub, uint32_t r[4]) {
    __asm__ volatile("cpuid" : "=a"(r[0]), "=b"(r[1]), "=c"(r[2]), "=d"(r[3]) : "a"(leaf), "c"(sub));
}

/* What CPUID says the time-stamp counter runs at, for nothing: leaf 15h
 * (crystal * EBX / EAX), else 16h (the base frequency in MHz). 0 when
 * neither says it (QEMU's default processors). */
static uint64_t os_hz_cpuid(void) {
    uint32_t r[4];
    os_cpuid(0, 0, r);
    uint32_t top = r[0];
    if (top >= 0x15) {
        os_cpuid(0x15, 0, r);
        if (r[0] && r[1] && r[2]) {
            return (uint64_t)r[2] * r[1] / r[0];
        }
    }
    if (top >= 0x16) {
        os_cpuid(0x16, 0, r);
        if (r[0] & 0xFFFF) {
            return (uint64_t)(r[0] & 0xFFFF) * 1000000;
        }
    }
    return 0;
}
#endif

/* The counter's rate: what was found before (an earlier call, sys's clock,
 * or ExitBootServices), else what the processor reports for nothing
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
    hz = os_hz_cpuid();
#endif
    if (hz) {
        return hz;
    }
#if !defined(OS_BARE_X86)
    uint64_t s0 = os_counter();
    if (os_uefi_stall(10000)) {
        return (os_counter() - s0) * 100;
    }
#endif
#if defined(__x86_64__) || defined(__i386__)
    hz = os_hz_pit();
#if defined(OS_BARE_X86)
    if (!hz) {
        hz = os_hz_hpet();
    }
    if (!hz) {
        hz = os_hz_pmtimer();
    }
#endif
#endif
    return hz;
}

/* Called by os_uefi_exit_boot_services before the firmware goes: the last
 * moment Stall can time the counter (an architecture that does not report
 * its rate, RISC-V, has nothing after it). Free where the processor says
 * the rate; Stall's 10 ms only where it does not. */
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

/* --- vector state (x86, 4.3) ---------------------------------------------- */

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

#define OS_STR2(x) #x
#define OS_STR(x)  OS_STR2(x)
#define OS_SYM(s)  OS_STR(__USER_LABEL_PREFIX__) #s

#if defined(__x86_64__) && defined(__ELF__)
#define OS_FRAME_WORDS 6 /* rbp rbx r12-r15 */
__asm__(".text\n.globl os_ctx_switch\nos_ctx_switch:\n"
        "  pushq %rbp\n  pushq %rbx\n  pushq %r12\n  pushq %r13\n  pushq %r14\n  pushq %r15\n"
        "  movq %rsp, (%rdi)\n  movq %rsi, %rsp\n"
        "  popq %r15\n  popq %r14\n  popq %r13\n  popq %r12\n  popq %rbx\n  popq %rbp\n  ret\n"
        ".globl os_thr_entry\nos_thr_entry:\n"
        "  andq $-16, %rsp\n  call os_thread_start\n  ud2\n");
#elif defined(__x86_64__)
#define OS_FRAME_WORDS 8 /* the Microsoft convention keeps rdi and rsi too */
__asm__(".text\n.globl os_ctx_switch\nos_ctx_switch:\n"
        "  pushq %rbp\n  pushq %rbx\n  pushq %rdi\n  pushq %rsi\n  pushq %r12\n  pushq %r13\n  pushq %r14\n  pushq %r15\n"
        "  movq %rsp, (%rcx)\n  movq %rdx, %rsp\n"
        "  popq %r15\n  popq %r14\n  popq %r13\n  popq %r12\n  popq %rsi\n  popq %rdi\n  popq %rbx\n  popq %rbp\n  ret\n"
        ".globl os_thr_entry\nos_thr_entry:\n"
        "  andq $-16, %rsp\n  subq $32, %rsp\n  call os_thread_start\n  ud2\n");
#elif defined(__i386__)
#define OS_FRAME_WORDS 4 /* ebp ebx esi edi */
__asm__(".text\n.globl " OS_SYM(os_ctx_switch) "\n" OS_SYM(os_ctx_switch) ":\n"
        "  pushl %ebp\n  pushl %ebx\n  pushl %esi\n  pushl %edi\n"
        "  movl 20(%esp), %eax\n  movl 24(%esp), %ecx\n  movl %esp, (%eax)\n  movl %ecx, %esp\n"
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

/* --- the threads' shared state ------------------------------------------- */

static struct {
    struct os_thr *current;
    struct os_thr *idle;
    os_spin       *unlock[2]; /* released by the context that runs next */
    struct os_thr *dead;      /* the thread that switched away for the last time */
} os_core;

static os_spin        os_sl;
static struct os_thr *os_rq_head, *os_rq_tail;
static struct os_thr *os_reap_list; /* under SL */
static int            os_started;
static uint64_t       os_next_id = 2; /* the main thread is 1 */
static uint32_t       os_live;        /* threads with a block, for the heap's capacity */
static struct os_thr  os_main_thr = {.id = 1, .state = OS_RUNNING, .heap_idx = ~0u, .name = "main"};

static struct {
    os_spin        lock;
    struct os_thr *head, *tail;
} os_buckets[OS_BUCKETS];

static os_spin         os_tl;
static struct os_thr **os_heap;
static uint32_t        os_heap_n, os_heap_cap;
static uint64_t        os_heap_min = UINT64_MAX; /* the earliest deadline, read without TL */

static inline struct os_thr *os_self(void) { return (struct os_thr *)os_self_raw(); }

static void os_rq_push(struct os_thr *t) {
    t->state = OS_READY;
    t->next  = 0;
    if (os_rq_tail) {
        os_rq_tail->next = t;
    } else {
        os_rq_head = t;
    }
    os_rq_tail = t;
}

static struct os_thr *os_rq_pop(void) {
    struct os_thr *t = os_rq_head;
    if (t) {
        os_rq_head = t->next;
        if (!os_rq_head) {
            os_rq_tail = 0;
        }
        t->next = 0;
    }
    return t;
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

static void os_canary_check(struct os_thr *t) {
    if (!t->stack_lo) {
        return; /* the main thread runs on the boot stack */
    }
    for (unsigned int i = 0; i < OS_CANARY / OS_W; ++i) {
        if (((uintptr_t *)t->stack_lo)[i] != os_canary_word(t->stack_lo, i)) {
            os_overflow(t);
        }
    }
}

/* --- switching ----------------------------------------------------------- */

/* Step 7 of 3.5, first thing in every resumed context. */
static void os_finish_switch(void) {
    if (os_core.dead) {
        os_core.dead->next = os_reap_list;
        os_reap_list       = os_core.dead;
        os_core.dead       = 0;
    }
    os_spin *a = os_core.unlock[0], *b = os_core.unlock[1];
    os_core.unlock[0] = os_core.unlock[1] = 0;
    if (b) {
        os_spin_unlock(b);
    }
    if (a) {
        os_spin_unlock(a);
    }
}

/* With interrupts off and SL held (released by the next context). */
static void os_switch(struct os_thr *from, struct os_thr *to) {
    os_canary_check(from);
#if defined(__x86_64__) || defined(__i386__)
    os_vec_save(from->vec);
#endif
    os_core.current = to;
    to->state       = OS_RUNNING;
    to->slice       = OS_QUANTUM;
    os_tls_set(to->tp);
    os_ctx_switch(&from->sp, to->sp);
    /* resumed: `from` is this thread again */
#if defined(__x86_64__) || defined(__i386__)
    os_vec_restore(from->vec);
#endif
    os_finish_switch();
}

/* Runs the next ready thread in place of the current one, with interrupts
 * off. `requeue`: the current thread goes to the tail of the queue; else
 * it has already been parked (a wait) or ended. `extra` is a lock the next
 * context releases after SL. */
static void os_timeouts(void);

static void os_schedule(int requeue, os_spin *extra) {
#if !defined(OS_BARE_X86)
    /* No tick of the scheduler's ends the waits here (UEFI keeps the timer),
     * and a thread that only yields never lets idle run: every switch does.
     * Not from a wait, whose bucket lock (`extra`) the timeout path would
     * take again. */
    if (!extra) {
        os_timeouts();
    }
#endif
    os_spin_lock(&os_sl);
    struct os_thr *cur  = os_core.current;
    struct os_thr *next = os_rq_pop();
    if (!next) {
        if (cur->state == OS_RUNNING) {
            cur->slice = OS_QUANTUM;
            os_spin_unlock(&os_sl);
            if (extra) {
                os_spin_unlock(extra);
            }
            return;
        }
        next = os_core.idle;
    }
    if (requeue && cur != os_core.idle && cur->state == OS_RUNNING) {
        os_rq_push(cur);
    }
    os_core.unlock[0] = &os_sl;
    os_core.unlock[1] = extra;
    os_switch(cur, next);
}

static void os_make_ready(struct os_thr *t) {
    uintptr_t f = os_irq_save();
    os_spin_lock(&os_sl);
    os_rq_push(t);
    os_spin_unlock(&os_sl);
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
    os_spin_lock(&os_sl);
    struct os_thr *l = os_reap_list;
    os_reap_list     = 0;
    os_spin_unlock(&os_sl);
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
            os_spin_lock(&os_sl);
            os_rq_push(t);
            os_spin_unlock(&os_sl);
        }
        if (__atomic_sub_fetch(&t->refs, 1, __ATOMIC_ACQ_REL) == 0) {
            /* its last reference: the block is freed in thread context */
            __atomic_add_fetch(&t->refs, 1, __ATOMIC_RELAXED);
            os_spin_lock(&os_sl);
            t->next      = os_reap_list;
            os_reap_list = t;
            os_spin_unlock(&os_sl);
        }
    }
}

/* --- the timer (x86 with no firmware, 6.2.2) -------------------------------- */

#if defined(OS_BARE_X86)

#define OS_VEC_PIT     0x20 /* IRQ 0 after the 8259s are moved */
#define OS_VEC_TICK    0x40
#define OS_VEC_RESCHED 0x41

static volatile uint32_t *os_lapic; /* xAPIC registers, or null in x2APIC mode */
static int                os_x2apic, os_have_lapic, os_no_tick;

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

/* The interrupt stubs: the vector, then the common entry, which saves every
 * general register and the vector state (on x86_64 after moving from the
 * IST stack to the interrupted stack, below its red zone, so a switch from
 * the handler leaves nothing on the shared interrupt stack), calls os_irq
 * and returns from the interrupt. cld first: DF may be set where it struck
 * (nolibc's memmove). */
#if defined(__x86_64__)
#define OS_IRQ_STUB(v) ".globl os_irq_" #v "\nos_irq_" #v ":\n  pushq $" #v "\n  jmp os_irq_common\n"
__asm__(".text\n" OS_IRQ_STUB(0x20) OS_IRQ_STUB(0x40) OS_IRQ_STUB(0x41)
        ".globl os_irq_spurious\nos_irq_spurious:\n  iretq\n"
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
        "  movq 120(%rbx), %rdi\n  movq %rdi, %rcx\n  subq $32, %rsp\n  call os_irq\n"
        "  movl os_xcr0_lo(%rip), %eax\n  movl os_xcr0_hi(%rip), %edx\n"
        "  cmpl $3, os_vec_kind(%rip)\n  je 4f\n"
        "  cmpl $2, os_vec_kind(%rip)\n  jne 3f\n  xrstor64 (%r12)\n  jmp 4f\n3:\n  fxrstor64 (%r12)\n4:\n"
        "  movq %rbx, %rsp\n"
        "  popq %r15\n  popq %r14\n  popq %r13\n  popq %r12\n  popq %r11\n  popq %r10\n  popq %r9\n  popq %r8\n"
        "  popq %rbp\n  popq %rdi\n  popq %rsi\n  popq %rdx\n  popq %rcx\n  popq %rbx\n  popq %rax\n"
        "  addq $8, %rsp\n  iretq\n");
#else
#define OS_IRQ_STUB(v) ".globl os_irq_" #v "\nos_irq_" #v ":\n  pushl $" #v "\n  jmp os_irq_common\n"
__asm__(".text\n" OS_IRQ_STUB(0x20) OS_IRQ_STUB(0x40) OS_IRQ_STUB(0x41)
        ".globl os_irq_spurious\nos_irq_spurious:\n  iretl\n"
        "os_irq_common:\n"
        "  cld\n  pushal\n  movl %esp, %ebx\n"
        "  subl os_vec_stack, %esp\n  andl $-64, %esp\n  movl %esp, %esi\n"
        "  movl os_xcr0_lo, %eax\n  movl os_xcr0_hi, %edx\n"
        "  cmpl $3, os_vec_kind\n  je 3f\n"
        "  cmpl $2, os_vec_kind\n  jne 1f\n"
        "  xorl %ecx, %ecx\n  movl $16, %edi\n"
        "7:\n  movl %ecx, 508(%esi,%edi,4)\n  decl %edi\n  jnz 7b\n"
        "  xsave (%esi)\n  jmp 3f\n"
        "1:\n  cmpl $1, os_vec_kind\n  jne 2f\n  fxsave (%esi)\n  jmp 3f\n2:\n  fnsave (%esi)\n3:\n"
        "  subl $12, %esp\n  pushl 32(%ebx)\n  call os_irq\n  addl $16, %esp\n"
        "  movl os_xcr0_lo, %eax\n  movl os_xcr0_hi, %edx\n"
        "  cmpl $3, os_vec_kind\n  je 6f\n"
        "  cmpl $2, os_vec_kind\n  jne 4f\n  xrstor (%esi)\n  jmp 6f\n"
        "4:\n  cmpl $1, os_vec_kind\n  jne 5f\n  fxrstor (%esi)\n  jmp 6f\n5:\n  frstor (%esi)\n6:\n"
        "  movl %ebx, %esp\n  popal\n  addl $4, %esp\n  iretl\n");
#endif

void os_irq_0x20(void);
void os_irq_0x40(void);
void os_irq_0x41(void);
void os_irq_spurious(void);

/* The tick: wake the expired waits, then preempt a thread whose
 * quantum ran out when another is ready. Interrupts are off. */
static void os_tick(void) {
    os_timeouts();
    struct os_thr *cur = os_core.current;
    if (cur == os_core.idle) {
        if (__atomic_load_n(&os_rq_head, __ATOMIC_RELAXED)) {
            os_schedule(0, 0);
        }
        return;
    }
    if (cur->slice > 1) {
        --cur->slice;
        return;
    }
    if (!__atomic_load_n(&os_rq_head, __ATOMIC_RELAXED)) {
        cur->slice = OS_QUANTUM;
        return;
    }
    os_schedule(1, 0);
}

__attribute__((used)) void os_irq(uintptr_t vec) {
    if (vec == OS_VEC_PIT) {
        os_outb(0x20, 0x20); /* the 8259's end of interrupt */
        os_tick();
    } else if (vec == OS_VEC_TICK) {
        os_lapic_write(0xB0, 0);
        os_tick();
    } else if (vec == OS_VEC_RESCHED) {
        os_lapic_write(0xB0, 0);
        os_schedule(1, 0);
    }
}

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

static void os_timer_start(void) {
    os_pic_quiet();
    for (unsigned int v = 0x20; v < 0x30; ++v) {
        os_x86_irq_gate(v, os_irq_spurious);
    }
    os_x86_irq_gate(0xFF, os_irq_spurious);
    uint32_t r[4];
    os_cpuid(1, 0, r);
    os_have_lapic = (r[3] & (1u << 9)) != 0;
    if (os_have_lapic) {
        uint64_t base = os_rdmsr(0x1B);
        if (!(base & (1u << 11))) {
            os_wrmsr(0x1B, base | (1u << 11));
        }
        os_x2apic = (base & (1u << 10)) != 0;
        os_lapic  = os_x2apic ? 0 : (volatile uint32_t *)(uintptr_t)(base & ~(uint64_t)0xFFF);
        os_lapic_write(0xF0, 0x1FF); /* enabled, spurious vector 0xFF */
        os_lapic_write(0x80, 0);     /* accept every priority */
        os_x86_irq_gate(OS_VEC_TICK, os_irq_0x40);
        os_x86_irq_gate(OS_VEC_RESCHED, os_irq_0x41);
        /* counts per ms: the crystal's rate when CPUID gives it, else
         * measured against the counter over 10 ms */
        uint32_t per_ms = 0;
        os_cpuid(0, 0, r);
        if (r[0] >= 0x15) {
            os_cpuid(0x15, 0, r);
            if (r[1] && r[2]) {
                per_ms = r[2] / 16 / 1000;
            }
        }
        os_lapic_write(0x3E0, 0x3);            /* divide by 16 */
        if (!per_ms) {
            /* 10 ms of the counter, whose rate the scheduler holds before
             * it starts: no other timer is needed, or waited on */
            uint64_t span = os_hz / 100, t0;
            os_lapic_write(0x320, 1u << 16);   /* masked */
            os_lapic_write(0x380, 0xFFFFFFFFu);
            t0 = os_counter();
            while (os_counter() - t0 < span) {
            }
            per_ms = (0xFFFFFFFFu - os_lapic_read(0x390)) / 10;
        }
        if (per_ms >= 100) {
            os_lapic_write(0x320, OS_VEC_TICK | (1u << 17)); /* periodic */
            os_lapic_write(0x380, per_ms);
            return;
        }
        os_have_lapic = 0;
    }
    /* no usable local APIC timer: PIT channel 0 at 1 kHz on IRQ 0 where an
     * 8254 counts; else no tick at all, threads switch when they block or
     * yield and the idle thread polls the deadlines */
    if (!os_hz_pit()) {
        os_no_tick = 1;
        return;
    }
    os_x86_irq_gate(OS_VEC_PIT, os_irq_0x20);
    os_outb(0x43, 0x34);
    os_outb(0x40, (uint8_t)1193);
    os_outb(0x40, (uint8_t)(1193 >> 8));
    os_outb(0x21, 0xFE);
}

static void os_timer_stop(void) {
    if (os_have_lapic) {
        os_lapic_write(0x320, 1u << 16);
    } else {
        os_outb(0x21, 0xFF);
    }
}

#endif /* OS_BARE_X86 */

/* --- the idle thread and the start --------------------------------------- */

/* Takes the head of the ready queue whenever there is one; else ends the
 * waits that timed out (under UEFI no tick of the scheduler's does) and
 * halts until an interrupt. Never allocates, never waits. */
static void os_idle_main(void *unused) {
    (void)unused;
    for (;;) {
        uintptr_t f = os_irq_save();
        os_timeouts();
        os_spin_lock(&os_sl);
        struct os_thr *next = os_rq_pop();
        if (next) {
            os_core.unlock[0] = &os_sl;
            os_switch(os_core.idle, next);
        } else {
            os_spin_unlock(&os_sl);
#if defined(OS_BARE_X86)
            if (os_no_tick) {
                os_pause(); /* no interrupt would end a halt */
            } else {
                os_idle_halt();
            }
#else
            /* the firmware's timer wakes a halt only while boot services
             * are up; after ExitBootServices no interrupt comes, and the
             * deadlines are polled */
            if (!os_uefi_exited) {
                os_idle_halt();
            } else {
                os_pause();
            }
#endif
        }
        os_irq_restore(f);
    }
}

void os_thread_start(void);
void os_tls_run_dtors(void);

/* One block for a thread: canary, stack, record, vector area, TLS. */
static struct os_thr *os_thr_alloc(size_t stack) {
    size_t rec = os_round(sizeof(struct os_thr), 64);
#if defined(__x86_64__) || defined(__i386__)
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
#if defined(__x86_64__) || defined(__i386__)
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
 * area, the idle thread, and on x86 with no firmware the timer. */
static int os_sched_start(void) {
    /* every deadline divides by it: sys hands it over before the first
     * create, and raises Unsupported where nothing knows it */
    if (!__atomic_load_n(&os_hz, __ATOMIC_ACQUIRE)) {
        os_thr_die("kairo: the scheduler was started without the counter's rate");
    }
#if defined(__x86_64__) || defined(__i386__)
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
#if !defined(OS_BARE_X86)
    os_fw_stack = (unsigned char *)mi_malloc_aligned(OS_FW_STACK, 64);
    if (!os_fw_stack) {
        return 0;
    }
#endif
    struct os_thr *idle = os_thr_alloc(OS_IDLE_STACK);
    if (!idle) {
        return 0;
    }
    idle->id    = 0;
    idle->entry = os_idle_main;
    memcpy(idle->name, "idle", 5);
    os_core.current = &os_main_thr;
    os_core.idle    = idle;
    __atomic_store_n(&os_started, 1, __ATOMIC_RELEASE);
#if defined(OS_BARE_X86)
    os_timer_start();
    __asm__ volatile("sti" ::: "memory");
#endif
    return 1;
}

/* A new thread's first C: the rest of the switch, interrupts on, entry,
 * then the end. */
__attribute__((used, noreturn)) void os_thread_start(void) {
    struct os_thr *self = os_self();
#if defined(__x86_64__) || defined(__i386__)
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
    os_spin_lock(&os_sl);
    self->state  = OS_DEAD;
    os_core.dead = self;
    os_spin_unlock(&os_sl);
    os_schedule(0, 0);
    __builtin_unreachable();
}

/* --- the firmware gate (UEFI) ----------------------------------------------
 *
 *   A thread's stack may be 64 KiB, and firmware calls are made for an
 *   application's stack: every firmware call of the runtime (uefi_rt.c:
 *   console, pages, Stall, ExitBootServices, the crash's Exit) goes through
 *   os_uefi_gate, which runs it on a stack of 128 KiB, the amount the UEFI
 *   specification gives a boot services caller, one call at a time. The
 *   main thread calls directly: its stack is the firmware's own. While a
 *   crash is reported nothing else runs, and the gate takes no lock. On
 *   aarch64 x18 is set again after the call (the platform register). The
 *   firmware's own interrupts still run on the interrupted stack. */

#if !defined(OS_BARE_X86)
static pthread_mutex_t os_fw_lock = PTHREAD_MUTEX_INITIALIZER;
extern void           *os_main_tp;
int                    os_crash_mine(void);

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
    if (self == &os_main_thr) {
        fn(arg);
    } else {
        /* the crash owner never waits for the lock: its holder may be
         * parked for good, and its frames on the gate's stack are dead */
        int owner = os_crash_mine();
        if (!owner) {
            pthread_mutex_lock(&os_fw_lock);
        }
        os_call_on_stack(fn, arg, os_fw_stack + OS_FW_STACK);
        if (!owner) {
            pthread_mutex_unlock(&os_fw_lock);
        }
    }
#if defined(__aarch64__)
    os_tls_set(self->tp);
#endif
}
#endif

/* --- the API sys::osthread and sys::sync call ---------------------------------- */

int os_thread_started(void) { return __atomic_load_n(&os_started, __ATOMIC_ACQUIRE); }

/* A crash on this core by a thread that does not own the crash: it never
 * runs again and the others go on, so a report the owner's handler is
 * still writing completes even when it yields or waits. Interrupts are off
 * (the crash gate). 0 when it cannot park: no scheduler yet, the idle
 * thread, or SL held (on one core, by this thread: a crash inside the
 * scheduler); the caller halts the core then. */
int os_thread_crash_park(void) {
    struct os_thr *cur = os_core.current;
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE) || !cur || cur == os_core.idle
        || __atomic_load_n(&os_sl.v, __ATOMIC_RELAXED)) {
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

/* main returned: every other thread stops. With no firmware the
 * timer stops and interrupts stay off for the halt; under UEFI no switch
 * happens without a call from a thread, and the firmware gets its image
 * back with interrupts as it lent them. */
void os_thread_shutdown(void) {
    if (!__atomic_load_n(&os_started, __ATOMIC_ACQUIRE)) {
        return;
    }
#if defined(OS_BARE_X86)
    os_irq_save();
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

/* one thread: a crash is always the owner's */
int os_thread_crash_park(void) { return 0; }

#endif /* OS_SCHED */

/* --- the main thread ----------------------------------------------------- */

extern int                           os_tls_live; /* nolibc_rt.c: read by the crash gate */
__attribute__((unused)) static void *os_fw_tp;    /* the firmware's value, put back on return */
void        *os_main_tp;

void os_thread_boot(void) {
    os_tls_image(&os_tls);
#if defined(__x86_64__) && defined(__ELF__)
    os_fw_tp = (void *)(uintptr_t)os_rdmsr(0xC0000100);
#elif defined(__x86_64__)
    os_fw_tp = (void *)(uintptr_t)os_rdmsr(0xC0000101);
#elif defined(__i386__)
    if (!os_tls_seg_init()) {
        os_thr_die("kairo: thread-local storage: the GDT cannot be extended");
    }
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

void os_thread_boot_undo(void) {
    __atomic_store_n(&os_tls_live, 0, __ATOMIC_RELEASE);
#if defined(__x86_64__) && defined(__ELF__)
    os_wrmsr(0xC0000100, (uintptr_t)os_fw_tp);
#elif defined(__x86_64__)
    os_wrmsr(0xC0000101, (uintptr_t)os_fw_tp);
#elif defined(__i386__)
    if (os_tls_gdt) {
        __asm__ volatile("lgdt %0" ::"m"(os_fw_gdtr) : "memory");
        os_tls_seg_load(os_fw_seg);
    }
#elif defined(__aarch64__)
    __asm__ volatile("mov x18, %0" ::"r"(os_fw_tp) : "memory");
#elif defined(__riscv)
    __asm__ volatile("mv tp, %0" ::"r"(os_fw_tp) : "memory");
#elif defined(__loongarch__)
    __asm__ volatile("move $tp, %0" ::"r"(os_fw_tp) : "memory");
#endif
}
