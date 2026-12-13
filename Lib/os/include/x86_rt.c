/* --- The Kairo Project ----------------------- Lib/os/include/x86_rt.c --- *
 *
 *   The x86 half of the runtime of a target with no OS (UEFI, BIOS): a
 *   console that needs nothing set up, and the CPU fault vectors.
 *
 *     console   os_x86_say writes to the first serial port (COM1, 0x3F8)
 *               and to the debug console port 0xE9 (QEMU's -debugcon,
 *               Bochs' port E9 hack). Port I/O works in real and in
 *               protected mode, before and after UEFI's ExitBootServices.
 *     faults    os_x86_faults_install points vectors 0 (#DE), 6 (#UD),
 *               13 (#GP) and 14 (#PF) at stubs that call os_fault (nolibc_rt.c)
 *               with rt/crash.h's message and signal, on a stack of their
 *               own: through IST 1 on x86_64, by loading ESP on i686, so a
 *               fault reaches the handler whatever the faulting code left in
 *               its stack pointer. Protected and long mode only; code built
 *               for 16-bit mode installs nothing.
 *
 *   The IDT is the one in use when the program has one with room for
 *   vector 14 (UEFI's, whose other vectors firmware still needs), else a
 *   table of 256 gates of this file's, every vector the #GP stub until
 *   os_x86_irq_gate gives it a handler (the scheduler's timer and wake-up
 *   interrupts, thread_rt.c). An interrupt gate gets a stack of its own
 *   through IST 2 on x86_64, so the red zone under the interrupted code's
 *   stack pointer is never written. On x86_64 IST 1 needs a TSS: the one
 *   the task register names, or, with none loaded, a TSS of this file's in
 *   a copy of the GDT with a descriptor for it appended. The copy keeps every
 *   selector the program uses.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "rt/crash.h"

__attribute__((noreturn)) void os_fault(const unsigned char *msg, size_t len, int sig);

/* --- console ------------------------------------------------------------- */

#define OS_COM1 0x3F8
#define OS_E9   0xE9

static inline void os_outb(uint16_t port, uint8_t v) { __asm__ volatile("outb %0, %1" ::"a"(v), "Nd"(port)); }
static inline uint8_t os_inb(uint16_t port) {
    uint8_t v;
    __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

static int os_com1_ready;

/* 115200 8N1, no interrupts. Set up once: a crash may come before main. */
static void os_com1_init(void) {
    os_outb(OS_COM1 + 1, 0x00); /* no interrupts */
    os_outb(OS_COM1 + 3, 0x80); /* DLAB on */
    os_outb(OS_COM1 + 0, 0x01); /* divisor 1: 115200 baud */
    os_outb(OS_COM1 + 1, 0x00);
    os_outb(OS_COM1 + 3, 0x03); /* 8N1, DLAB off */
    os_outb(OS_COM1 + 2, 0xC7); /* FIFO on and cleared */
    os_outb(OS_COM1 + 4, 0x03); /* DTR, RTS */
    os_com1_ready = 1;
}

static void os_x86_put(unsigned char c) {
    /* a missing UART reads 0xFF: bounded wait, so a machine with no COM1
     * still reaches port E9 */
    for (int i = 0; i < 100000 && !(os_inb(OS_COM1 + 5) & 0x20); ++i) {
    }
    os_outb(OS_COM1, c);
    os_outb(OS_E9, c);
}

void os_x86_say(const unsigned char *msg, size_t len) {
    if (!os_com1_ready) {
        os_com1_init();
    }
    for (size_t i = 0; i < len; ++i) {
        if (msg[i] == '\n') {
            os_x86_put('\r');
        }
        os_x86_put(msg[i]);
    }
}

/* --- faults -------------------------------------------------------------- */

/* One row of the table per vector a stub serves, in the stubs' order. */
static const struct {
    const char *msg;
    size_t      len;
    int         sig;
    int         vec;
} os_x86_faults[] = {
    {KAIRO_RT_FAULT_MSG_DE, sizeof KAIRO_RT_FAULT_MSG_DE - 1, KAIRO_RT_SIG_FPE, 0},
    {KAIRO_RT_FAULT_MSG_UD, sizeof KAIRO_RT_FAULT_MSG_UD - 1, KAIRO_RT_SIG_ILL, 6},
    {KAIRO_RT_FAULT_MSG_GP, sizeof KAIRO_RT_FAULT_MSG_GP - 1, KAIRO_RT_SIG_SEGV, 13},
    {KAIRO_RT_FAULT_MSG_PF, sizeof KAIRO_RT_FAULT_MSG_PF - 1, KAIRO_RT_SIG_SEGV, 14},
};

#define OS_FAULTS (sizeof os_x86_faults / sizeof os_x86_faults[0])

/* Set by the scheduler (thread_rt.c) where threads have guard pages: called
 * with the address of every #PF, it reports a stack overflow and does not
 * return when the address is the running thread's guard page. */
void (*os_x86_pf_hook)(uintptr_t addr);

/* What a stub calls with its row. Takes the row in the first argument of
 * both x86_64 conventions (the stub sets RDI and RCX): a UEFI image uses
 * Microsoft's. */
__attribute__((noreturn, used)) void os_x86_fault(size_t row) {
#if !defined(__kairo_env_code16__)
    if (os_x86_faults[row].vec == 14 && os_x86_pf_hook) {
        uintptr_t addr;
        __asm__ volatile("mov %%cr2, %0" : "=r"(addr));
        os_x86_pf_hook(addr);
    }
#endif
    os_fault((const unsigned char *)os_x86_faults[row].msg, os_x86_faults[row].len, os_x86_faults[row].sig);
}

#if (defined(__i386__) || defined(__x86_64__)) && !defined(__kairo_env_code16__)

/* the stack every stub runs on; the faulting one may be what broke */
static unsigned char os_fault_stack[16384] __attribute__((aligned(16), used));
/* the stack os_x86_irq_gate's gates enter on (x86_64, through IST) */
static unsigned char os_irq_stack[8192] __attribute__((aligned(16)));

#define OS_STR2(x) #x
#define OS_STR(x)  OS_STR2(x)
#define OS_SYM(s)  OS_STR(__USER_LABEL_PREFIX__) #s

/* os_x86_stub_<row>. The CPU has pushed its frame (and an error code for
 * #GP and #PF) on whatever stack it had; none of it is read. */
#if defined(__x86_64__)
#define OS_STUB(row)                                                                                               \
    "  .globl " OS_SYM(os_x86_stub_##row) "\n" OS_SYM(os_x86_stub_##row) ":\n"                                     \
    "  andq $-16, %rsp\n"                                                                                          \
    "  subq $32, %rsp\n"                                                                                           \
    "  movl $" #row ", %edi\n"                                                                                     \
    "  movl $" #row ", %ecx\n"                                                                                     \
    "  call " OS_SYM(os_x86_fault) "\n"
#else
/* i686 has no IST: the one fault stack goes to the first core that faults,
 * taken with registers alone; a core that faults after it halts at once
 * (the first one's crash stops it anyway, and the stack is in use). */
#define OS_STUB(row)                                                                                               \
    "  .globl " OS_SYM(os_x86_stub_##row) "\n" OS_SYM(os_x86_stub_##row) ":\n"                                     \
    "  lock btsl $0, " OS_SYM(os_fault_stack_taken) "\n"                                                           \
    "  jc 1f\n"                                                                                                    \
    "  movl $" OS_SYM(os_fault_stack) "+16384, %esp\n"                                                             \
    "  pushl $" #row "\n"                                                                                          \
    "  call " OS_SYM(os_x86_fault) "\n"                                                                            \
    "1:\n  cli\n  hlt\n  jmp 1b\n"
__attribute__((used)) static uint32_t os_fault_stack_taken;
#endif

__asm__(".text\n" OS_STUB(0) OS_STUB(1) OS_STUB(2) OS_STUB(3));

void os_x86_stub_0(void);
void os_x86_stub_1(void);
void os_x86_stub_2(void);
void os_x86_stub_3(void);

static void (*const os_x86_stubs[OS_FAULTS])(void) = {os_x86_stub_0, os_x86_stub_1, os_x86_stub_2, os_x86_stub_3};

struct __attribute__((packed)) os_dtr {
    uint16_t  limit;
    uintptr_t base;
};

static uint16_t os_cs(void) {
    uint16_t cs;
    __asm__ volatile("mov %%cs, %0" : "=r"(cs));
    return cs;
}

#if defined(__x86_64__)

struct os_gate {
    uint16_t off0;
    uint16_t sel;
    uint8_t  ist;
    uint8_t  type;
    uint16_t off1;
    uint32_t off2;
    uint32_t zero;
};

struct __attribute__((packed)) os_tss {
    uint32_t r0;
    uint64_t rsp[3];
    uint64_t r1;
    uint64_t ist[7];
    uint64_t r2;
    uint16_t r3;
    uint16_t iomap;
};

static struct os_tss os_tss;
/* what os_x86_faults_uninstall gives back: the IST slots this file filled in
 * the firmware's TSS, and its GDT when this file loaded a copy */
static uint64_t     *os_fw_ist[2];
static unsigned int  os_fw_ists;
static struct os_dtr os_fw_gdt;
static int           os_fw_gdt_kept;
/* the copied GDT and the TSS descriptor after it */
static uint64_t os_gdt[64] __attribute__((aligned(16)));

/* The IST slot that holds the stack whose top is `top`: one of the TSS the
 * task register names, or the next of this file's TSS; 0 (the interrupted
 * stack) when neither has room. */
static uint8_t os_x86_ist_for(uint64_t top) {
    struct os_dtr gdtr;
    uint16_t      tr;
    __asm__ volatile("sgdt %0" : "=m"(gdtr));
    __asm__ volatile("str %0" : "=r"(tr));
    /* a selector past the table's end is a TSS an earlier image loaded into
     * its own GDT copy and left in the task register when it returned */
    if (tr && (size_t)(tr & ~7u) + 16 <= (size_t)gdtr.limit + 1) {
        const uint8_t *d    = (const uint8_t *)gdtr.base + (tr & ~7u);
        uint64_t       base = d[2] | (uint64_t)d[3] << 8 | (uint64_t)d[4] << 16 | (uint64_t)d[7] << 24
                     | (uint64_t)(*(const uint32_t *)(d + 8)) << 32;
        struct os_tss *t = (struct os_tss *)(uintptr_t)base;
        for (int i = 0; i < 7; ++i) {
            if (t->ist[i] == 0 || t->ist[i] == top) {
                if (t->ist[i] == 0 && os_fw_ists < sizeof os_fw_ist / sizeof os_fw_ist[0]) {
                    os_fw_ist[os_fw_ists++] = &t->ist[i];
                }
                t->ist[i] = top;
                return (uint8_t)(i + 1);
            }
        }
        return 0;
    }
    size_t old = (size_t)gdtr.limit + 1;
    if (old % 8 || old + 16 > sizeof os_gdt) {
        return 0;
    }
    if (!os_fw_gdt_kept) {
        os_fw_gdt      = gdtr;
        os_fw_gdt_kept = 1;
    }
    memcpy(os_gdt, (const void *)gdtr.base, old);
    os_tss.ist[0] = top;
    os_tss.ist[1] = (uint64_t)(uintptr_t)(os_irq_stack + sizeof os_irq_stack);
    os_tss.iomap  = sizeof os_tss;
    uint64_t b    = (uint64_t)(uintptr_t)&os_tss;
    uint64_t lim  = sizeof os_tss - 1;
    /* 64-bit available TSS, present */
    os_gdt[old / 8] = (lim & 0xFFFF) | (b & 0xFFFFFF) << 16 | (uint64_t)0x89 << 40 | ((lim >> 16) & 0xF) << 48
                    | ((b >> 24) & 0xFF) << 56;
    os_gdt[old / 8 + 1] = b >> 32;
    struct os_dtr ng    = {(uint16_t)(old + 16 - 1), (uintptr_t)os_gdt};
    uint16_t      sel   = (uint16_t)old;
    __asm__ volatile("lgdt %0" ::"m"(ng));
    __asm__ volatile("ltr %0" ::"r"(sel));
    return 1;
}

static void os_x86_gate(struct os_gate *g, void (*fn)(void), uint8_t ist) {
    uintptr_t a = (uintptr_t)fn;
    g->off0     = (uint16_t)a;
    g->sel      = os_cs();
    g->ist      = ist;
    g->type     = 0x8E; /* interrupt gate, present, ring 0 */
    g->off1     = (uint16_t)(a >> 16);
    g->off2     = (uint32_t)(a >> 32);
    g->zero     = 0;
}

#else

struct os_gate {
    uint16_t off0;
    uint16_t sel;
    uint8_t  zero;
    uint8_t  type;
    uint16_t off1;
};

static uint8_t os_x86_ist_for(uint64_t top) {
    (void)top;
    return 0;
}

static void os_x86_gate(struct os_gate *g, void (*fn)(void), uint8_t ist) {
    (void)ist;
    uintptr_t a = (uintptr_t)fn;
    g->off0     = (uint16_t)a;
    g->sel      = os_cs();
    g->zero     = 0;
    g->type     = 0x8E;
    g->off1     = (uint16_t)(a >> 16);
}

#endif

static struct os_gate os_idt[256] __attribute__((aligned(16)));

/* the IDT in use before os_x86_faults_install and the gates it replaced */
static struct os_dtr  os_fw_idt;
static struct os_gate os_fw_gates[OS_FAULTS];
static int            os_faults_in;

void os_x86_faults_install(void) {
    struct os_dtr idtr;
    __asm__ volatile("sidt %0" : "=m"(idtr));
    os_fw_idt = idtr;
    struct os_gate *idt = (struct os_gate *)idtr.base;
    /* a loader's real-mode IVT (limit 0x3FF at 0) or no table: ours */
    if ((size_t)idtr.limit + 1 < 15 * sizeof(struct os_gate) || idtr.base == 0) {
        idt          = os_idt;
        idtr.base    = (uintptr_t)os_idt;
        idtr.limit   = sizeof os_idt - 1;
        for (size_t i = 0; i < 256; ++i) {
            /* a vector with no stub of its own is a general protection fault */
            os_x86_gate(&os_idt[i], os_x86_stubs[2], 0);
        }
    }
    uint8_t ist = os_x86_ist_for((uint64_t)(uintptr_t)(os_fault_stack + sizeof os_fault_stack));
    for (size_t r = 0; r < OS_FAULTS; ++r) {
        os_fw_gates[r] = idt[os_x86_faults[r].vec];
        os_x86_gate(&idt[os_x86_faults[r].vec], os_x86_stubs[r], ist);
    }
    __asm__ volatile("lidt %0" ::"m"(idtr));
    os_faults_in = 1;
}

/* Puts back what os_x86_faults_install changed, before the image returns
 * to firmware: the firmware's gates (they point at its handlers, ours go
 * away with the image), its IDT and GDT, and the IST slots of its TSS. The
 * task register keeps this file's TSS, it cannot be emptied; no gate of the
 * firmware's has an IST, so nothing reads it, and the next image's
 * os_x86_ist_for sees the selector is past the firmware's GDT. */
void os_x86_faults_uninstall(void) {
    if (!os_faults_in) {
        return;
    }
    os_faults_in = 0;
    if (os_fw_idt.base != (uintptr_t)os_idt) {
        struct os_gate *idt = (struct os_gate *)os_fw_idt.base;
        for (size_t r = 0; r < OS_FAULTS; ++r) {
            idt[os_x86_faults[r].vec] = os_fw_gates[r];
        }
    }
    __asm__ volatile("lidt %0" ::"m"(os_fw_idt));
#if defined(__x86_64__)
    while (os_fw_ists) {
        *os_fw_ist[--os_fw_ists] = 0;
    }
    if (os_fw_gdt_kept) {
        __asm__ volatile("lgdt %0" ::"m"(os_fw_gdt));
    }
#endif
}

/* This file's IDT for the cores the scheduler owns (thread_rt.c): every
 * vector the #GP stub, the fault rows their stubs, all on IST 1, the stack
 * of each core's own TSS. The scheduler adds its interrupts with
 * os_x86_own_gate and loads the table on each core. */
void *os_x86_own_idt(void) {
    for (size_t i = 0; i < 256; ++i) {
        os_x86_gate(&os_idt[i], os_x86_stubs[2], 1);
    }
    for (size_t r = 0; r < OS_FAULTS; ++r) {
        os_x86_gate(&os_idt[os_x86_faults[r].vec], os_x86_stubs[r], 1);
    }
    return os_idt;
}

void os_x86_own_gate(unsigned int vec, void (*fn)(void), unsigned int ist) {
    if (vec < 256) {
        os_x86_gate(&os_idt[vec], fn, (uint8_t)ist);
    }
}

/* Points vector `vec` of the IDT in use at `fn`, an interrupt gate on the
 * interrupt stack (x86_64). 0 when the table has no such vector. */
int os_x86_irq_gate(unsigned int vec, void (*fn)(void)) {
    struct os_dtr idtr;
    __asm__ volatile("sidt %0" : "=m"(idtr));
    if (vec >= 256 || ((size_t)idtr.limit + 1) / sizeof(struct os_gate) <= vec) {
        return 0;
    }
    os_x86_gate((struct os_gate *)idtr.base + vec, fn,
                os_x86_ist_for((uint64_t)(uintptr_t)(os_irq_stack + sizeof os_irq_stack)));
    return 1;
}

#else

void os_x86_faults_install(void) {}
void os_x86_faults_uninstall(void) {}
void *os_x86_own_idt(void) { return 0; }
void  os_x86_own_gate(unsigned int vec, void (*fn)(void), unsigned int ist) {
    (void)vec;
    (void)fn;
    (void)ist;
}

#endif
