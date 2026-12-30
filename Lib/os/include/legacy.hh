/* --- The Kairo Project ---------------------- Lib/os/include/legacy.hh --- *
 *
 *   The C++ side of os::legacy's BIOS areas: the software-interrupt
 *   primitive and the structures the BIOS reads and writes.
 *
 *   A BIOS service is called with `int <n>` in real mode, arguments and
 *   results in registers. os::intNN loads the six general registers from a
 *   bios_regs, raises the interrupt and stores them back with the carry and
 *   zero flags. Two transports, one API: 16-bit code (a code16 triple) runs
 *   the `int` itself; 32-bit code (i686-unknown-none-elf) leaves protected
 *   mode for the call through a real-mode thunk (legacy_rt.c) and its
 *   operands in memory move through low memory (BIOS_LOW_BUF,
 *   BIOS_LOW_PKT). 64-bit code has no transport.
 *
 *   Segments: the stubs load ES from bios_regs::es and leave DS as it is,
 *   0 after the start code of a boot-sector or flat image. A buffer a
 *   service takes in ES:BX or ES:DI is anywhere in the first MiB, split
 *   into segment and offset by bios_buffer, which refuses one past it; a
 *   packet or result taken in DS:SI must lie below 64 KiB (a static or a
 *   local does, the heap of a flat image may not). ES is restored after
 *   the call: a service that returns a far pointer in ES (int 13h AH=08h
 *   for a floppy) leaves it changed. CS is the code's own segment in a flat
 *   image, not 0 (Linker/API/Flavor/Image.k). In 32-bit code a buffer or a
 *   packet out of those reaches is moved through low memory instead, when
 *   it fits there.
 *
 *   The layouts are those of the VBE 3.0 specification, the EDD
 *   specification and the ACPI specification's address map; each has its
 *   size asserted.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

namespace os {

typedef unsigned char      bios_u8;
typedef unsigned short     bios_u16;
typedef unsigned int       bios_u32;
typedef unsigned long long bios_u64;
typedef __SIZE_TYPE__      bios_size;

/* What a stub loads before the interrupt and stores after it. */
struct bios_regs {
    bios_u32 eax, ebx, ecx, edx, esi, edi;
    bios_u8  carry; /* CF after the call: most services' error flag */
    bios_u8  zero;  /* ZF after the call */
    bios_u16 es;    /* ES for the call: a buffer's segment (bios_buffer) */
#if defined(__i386__) && !defined(__kairo_env_code16__)
    /* 32-bit code: what moves through low memory for this call, copied
     * there before it and back after (bios_int): a buffer bios_buffer
     * placed in BIOS_LOW_BUF, a packet bios_packet placed in BIOS_LOW_PKT */
    void    *buf_at;
    bios_u32 buf_size;
    void    *pkt_at;
    bios_u32 pkt_size;
#endif
};
static_assert(__builtin_offsetof(bios_regs, carry) == 24); /* the stubs' and the thunk's offsets */
static_assert(__builtin_offsetof(bios_regs, es) == 26);
#if !defined(__i386__) || defined(__kairo_env_code16__)
static_assert(sizeof(bios_regs) == 28); /* es takes what was padding */
#else
/* The low memory of 32-bit code's calls, under the boot sector's 0x7C00:
 * legacy_rt.c keeps the thunk and its stack below BIOS_LOW_BUF. */
constexpr bios_u32 BIOS_LOW_BUF      = 0x1800; /* ES:BX, ES:DI buffers: 24 KiB, 48 sectors */
constexpr bios_u32 BIOS_LOW_BUF_SIZE = 0x6000;
constexpr bios_u32 BIOS_LOW_PKT      = 0x7800; /* DS:SI packets, DS being 0 */
constexpr bios_u32 BIOS_LOW_PKT_SIZE = 0x400;
#endif

#if defined(__KAIRO_SYSTEM_STATIC_HEAP__) && defined(__i386__)
/* With threads (Lib/os/include/thread_rt.c) each call runs alone, on the
 * boot core, which the BIOS's interrupts reach: the BIOS is not reentrant,
 * and 16-bit code's stub writes its vector into its own code, 32-bit
 * code's thunk has one low memory. In 32-bit code the scheduler also gives
 * the 8259s back to the BIOS for the call. A boot sector (--freestanding)
 * pays nothing */
extern "C" void os_bios_enter(void) noexcept;
extern "C" void os_bios_leave(void) noexcept;
#endif

/* Reads CMOS register `reg`, or writes `*put` to it. The index port (70h)
 * and the data port (71h) are one access: whatever selects another register
 * in between makes it read or write the wrong one. So interrupts are off,
 * the index's bit 7 masks NMI, `word` holds other cores out, and no BIOS
 * call, which uses the pair itself, runs meanwhile. Register 0Dh, which is
 * read-only, stays selected with NMI let in again. A core stopped by a crash
 * may hold `word` for good: the wait for it ends */
static inline bios_u8 cmos_access(bios_u32 *word, bios_u8 reg, const bios_u8 *put) {
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__) && defined(__i386__)
    os_bios_enter();
#endif
    bios_size flags;
    bios_u8   v = 0;
#if defined(__x86_64__)
    /* the push must not land in the red zone */
    __asm__ volatile("leaq -128(%%rsp), %%rsp; pushfq; popq %0; leaq 128(%%rsp), %%rsp; cli" : "=r"(flags)::"memory");
#else
    __asm__ volatile("pushfl; popl %0; cli" : "=r"(flags)::"memory");
#endif
    for (bios_u32 n = 0; __atomic_exchange_n(word, 1, __ATOMIC_ACQUIRE) && n < 1000000; ++n) {
        __asm__ volatile("pause");
    }
    __asm__ volatile("outb %0, $0x70" ::"a"((bios_u8)(0x80 | reg)));
    if (put) {
        __asm__ volatile("outb %0, $0x71" ::"a"(*put));
    } else {
        __asm__ volatile("inb $0x71, %0" : "=a"(v));
    }
    __asm__ volatile("outb %0, $0x70" ::"a"((bios_u8)0x0D));
    __atomic_store_n(word, 0, __ATOMIC_RELEASE);
    if (flags & 0x200) {
        __asm__ volatile("sti" ::: "memory");
    }
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__) && defined(__i386__)
    os_bios_leave();
#endif
    return v;
}

/* An all-zero bios_regs with EAX set: how every wrapper starts. Not inlined:
 * the zeroing is larger than a call, and a boot sector has 510 bytes. */
__attribute__((noinline)) static inline bios_regs bios_call(bios_u32 eax) {
    bios_regs r = {};
    r.eax       = eax;
    return r;
}

/* The drive the machine booted from, as a BIOS drive number (0x00 the first
 * floppy, 0x80 the first hard disk), and the partition on it, numbered from
 * 0 as Multiboot numbers them (the primary entries, then the logical ones
 * from 4). The start code keeps both: DL at the entry of 16-bit code, which
 * a boot sector's start code also keeps, or a Multiboot loader's boot device.
 * 0xFF when nothing said. Weak references: an image with no start code
 * (--entry, --freestanding) defines neither and reads 0xFF, and a boot
 * sector's linker script places __boot_drive with no byte from elsewhere. */
extern "C" __attribute__((weak)) bios_u8 __boot_drive;
extern "C" __attribute__((weak)) bios_u8 __boot_partition;
static inline bios_u8 boot_drive() { return &__boot_drive ? __boot_drive : 0xFF; }
static inline bios_u8 boot_partition() { return &__boot_partition ? __boot_partition : 0xFF; }

/* `size` bytes at `buf` as a real-mode far pointer, the segment in the high
 * word and the offset (0 to 15) in the low; 0 for a null buffer or one that
 * ends past 1 MiB, which real mode cannot address. The offset and size stay
 * in one segment: size is at most 64 KiB less the offset. */
static inline bios_u32 bios_far(const void *buf, bios_u32 size) {
    bios_size a = (bios_size)buf;
    if (a == 0 || size > 0x10000 - (a & 15) || a > 0x100000 - size) {
        return 0;
    }
    return (bios_u32)(a >> 4) << 16 | (bios_u32)(a & 15);
}

/* Points ES and `offset` (r's BX or DI) at `buf` for a service that takes
 * ES:BX or ES:DI. False, with nothing set, when bios_far refuses `buf`: the
 * caller returns an error then, never calls the BIOS. */
static inline bool bios_buffer(bios_regs &r, bios_u32 &offset, const void *buf, bios_u32 size) {
    bios_u32 at = bios_far(buf, size);
#if defined(__i386__) && !defined(__kairo_env_code16__)
    /* 32-bit code: through BIOS_LOW_BUF, which bios_int fills and empties */
    if (at == 0 && buf && size <= BIOS_LOW_BUF_SIZE) {
        r.buf_at   = const_cast<void *>(buf);
        r.buf_size = size;
        at         = bios_far(reinterpret_cast<const void *>(static_cast<bios_size>(BIOS_LOW_BUF)), size);
    }
#endif
    if (at == 0) {
        return false;
    }
    r.es   = (bios_u16)(at >> 16);
    offset = at & 0xFFFF;
    return true;
}

#if defined(__i386__) && !defined(__kairo_env_code16__)
/* Points `si` (r's SI) at `p`, `size` bytes a service takes in DS:SI (DS
 * is 0): `p` itself when it lies below 64 KiB, else BIOS_LOW_PKT, which
 * bios_int fills and empties. False for a null `p` or one too large. */
static inline bool bios_packet(bios_regs &r, bios_u32 &si, const void *p, bios_u32 size) {
    bios_size a = (bios_size)p;
    if (a == 0 || size > BIOS_LOW_PKT_SIZE) {
        return false;
    }
    if (a <= 0x10000 - size) {
        si = (bios_u32)a;
        return true;
    }
    r.pkt_at   = const_cast<void *>(p);
    r.pkt_size = size;
    si         = BIOS_LOW_PKT;
    return true;
}
#endif

#if defined(__kairo_env_code16__)
/* One stub serves every vector: it writes the vector into its own `int`
 * instruction, which real-mode code may do (it runs from RAM), through CS
 * since the code's segment is not DS's in a flat image, and is never
 * inlined, so a 510-byte boot sector pays for it once. A vector the caller
 * knows is an immediate there, not a register load.
 *
 * The registers are moved by the stub itself: six of them carry values, so
 * none is left for the compiler to address the bios_regs through. Every
 * register is saved first (pushal) and restored last: some BIOSes return
 * from int 10h and int 13h with EBP changed, and EBP cannot be named as
 * clobbered where it is the frame pointer; one pushal is also smaller than
 * the compiler's saves of the three callee-saved registers the call
 * changes. ES is saved by hand too (see the top). Nothing between the
 * interrupt and the two set instructions changes the flags. A service may
 * leave protected mode with 64 KiB segment limits (int 15h AH=87h, a
 * firmware's own 32-bit calls): the limits are set again right after the
 * interrupt, before the results are stored, or the next access past 64 KiB
 * faults. A flat image's code segment has the routine that sets them
 * (__kairo_unreal, a 16-bit near call that keeps every register, the flags
 * and IF); a boot sector has none, and the weak reference is 0 there. CX,
 * which holds a result by then, is saved around the call's address. */
__attribute__((noinline)) static inline void bios_int(bios_u8 vec, bios_regs *r) {
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
    os_bios_enter();
#endif
    __asm__ volatile("pushal\n\t"
                     "movb %b1, %%cs:1f+1\n\t"
                     "pushw %%es\n\t"
                     "pushl %%eax\n\t"
                     "movw 26(%%eax), %%es\n\t"
                     "movl 4(%%eax), %%ebx\n\t"
                     "movl 8(%%eax), %%ecx\n\t"
                     "movl 12(%%eax), %%edx\n\t"
                     "movl 16(%%eax), %%esi\n\t"
                     "movl 20(%%eax), %%edi\n\t"
                     "movl (%%eax), %%eax\n"
                     "1:\tint $0\n\t"
                     "pushw %%cx\n\t"
                     ".weak __kairo_unreal\n\t"
                     "movw $__kairo_unreal, %%cx\n\t"
                     "jcxz 2f\n\t"
                     "callw *%%cx\n"
                     "2:\tpopw %%cx\n\t"
                     "xchgl %%eax, (%%esp)\n\t"
                     "movl %%ebx, 4(%%eax)\n\t"
                     "movl %%ecx, 8(%%eax)\n\t"
                     "movl %%edx, 12(%%eax)\n\t"
                     "movl %%esi, 16(%%eax)\n\t"
                     "movl %%edi, 20(%%eax)\n\t"
                     "setc 24(%%eax)\n\t"
                     "setz 25(%%eax)\n\t"
                     "popl (%%eax)\n\t"
                     "popw %%es\n\t"
                     "popal"
                     :
                     : "a"(r), "di"((bios_u32)vec)
                     : "memory", "cc");
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
    os_bios_leave();
#endif
}
#elif defined(__i386__)
/* 32-bit code: whether the BIOS can be called (a BIOS booted the machine
 * and the thunk's low memory is free), and one call through the thunk,
 * both legacy_rt.c's. */
extern "C" int  os_bios_ready(void) noexcept;
extern "C" void os_bios_int32(unsigned int vec, void *regs) noexcept;

/* The same call from 32-bit code: what bios_buffer and bios_packet placed
 * in low memory is copied there, the thunk runs the `int` in real mode, and
 * it is copied back. With no BIOS to call (os_bios_ready) nothing runs: the
 * carry flag is set and AH is 0x86, "function not supported". */
__attribute__((noinline)) static inline void bios_int(bios_u8 vec, bios_regs *r) {
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
    os_bios_enter();
#endif
    void *buf = reinterpret_cast<void *>(static_cast<bios_size>(BIOS_LOW_BUF));
    void *pkt = reinterpret_cast<void *>(static_cast<bios_size>(BIOS_LOW_PKT));
    if (os_bios_ready()) {
        if (r->buf_at) {
            __builtin_memcpy(buf, r->buf_at, r->buf_size);
        }
        if (r->pkt_at) {
            __builtin_memcpy(pkt, r->pkt_at, r->pkt_size);
        }
        os_bios_int32(vec, r);
        if (r->buf_at) {
            __builtin_memcpy(r->buf_at, buf, r->buf_size);
        }
        if (r->pkt_at) {
            __builtin_memcpy(r->pkt_at, pkt, r->pkt_size);
        }
    } else {
        r->carry = 1;
        r->eax   = (r->eax & ~0xFF00u) | 0x8600u;
    }
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
    os_bios_leave();
#endif
}
#endif

#if defined(__i386__)
/* Whether a BIOS call reaches the BIOS: always in 16-bit code, which runs
 * where it is; in 32-bit code when legacy_rt.c's thunk can. */
static inline bool bios_present() {
#if defined(__kairo_env_code16__)
    return true;
#else
    return os_bios_ready() != 0;
#endif
}

static inline void int10(bios_regs &r) { bios_int(0x10, &r); } /* video, VBE */
static inline void int13(bios_regs &r) { bios_int(0x13, &r); } /* disk */
static inline void int15(bios_regs &r) { bios_int(0x15, &r); } /* system: memory map, A20, APM */
static inline void int16(bios_regs &r) { bios_int(0x16, &r); } /* keyboard */
static inline void int1a(bios_regs &r) { bios_int(0x1A, &r); } /* time, PCI BIOS */
#endif

#if defined(__kairo_env_code16__)
/* Leaves for code loaded at `address` (below 64 KiB) and never returns, with
 * `drive` in DL: how the BIOS itself enters a boot sector, at 0:address, so
 * the next stage can be one. A far jump: a flat image's CS is not 0. */
[[noreturn]] static inline void bios_chain(bios_u32 address, bios_u8 drive) {
    __asm__ volatile("pushw $0\n\tpushw %%ax\n\tlretw" : : "a"(address), "d"((bios_u32)drive));
    __builtin_unreachable();
}
#endif

#pragma pack(push, 1)

/* int 15h E820: one range of the address map. */
struct e820_entry {
    bios_u64 base;
    bios_u64 length;
    bios_u32 kind; /* the range type: E820_USABLE, ... (`type` is a Kairo keyword) */
    bios_u32 attributes; /* ACPI 3.0 extended attributes; valid when the call returned 24 bytes */
};
static_assert(sizeof(e820_entry) == 24);

#if defined(__i386__)
/* One step of the E820 walk (AX=E820h), for os::legacy::int15::e820 and the
 * start code (legacy_start.cc). `next` is 0 for the first call and is
 * updated; 0 when no entry was written (and `next` is then 0), else the
 * bytes written, 20 or 24. */
static inline bios_u32 e820_next(e820_entry *entry, bios_u32 *next) {
    entry->attributes = 1; /* E820_ATTR_ENABLED, for a BIOS that writes 20 bytes */
    bios_regs r       = bios_call(0xE820);
    r.ebx             = *next;
    r.ecx             = 24;
    r.edx             = 0x534D4150; /* "SMAP" */
    if (!bios_buffer(r, r.edi, entry, sizeof(*entry))) {
        *next = 0;
        return 0;
    }
    int15(r);
    if (r.carry != 0 || r.eax != 0x534D4150) {
        *next = 0;
        return 0;
    }
    *next = r.ebx;
    return r.ecx;
}
#endif

/* int 13h AH=42h: the disk address packet. */
struct disk_address_packet {
    bios_u8  size; /* 16 */
    bios_u8  reserved;
    bios_u16 count;          /* sectors to transfer; the BIOS writes back the number done */
    bios_u16 buffer_offset;  /* the buffer, as segment:offset */
    bios_u16 buffer_segment;
    bios_u64 lba;
};
static_assert(sizeof(disk_address_packet) == 16);

#if defined(__i386__) && !defined(__kairo_env_code16__)
/* 32-bit code: a packet whose buffer is a linear address, not a far
 * pointer (os::legacy::int13::packet). `reserved` holds BIOS_DAP_LINEAR and
 * the two buffer words the address, low word first; bios_dap turns it into
 * a far pointer when the call is made. */
constexpr bios_u8 BIOS_DAP_LINEAR = 1;

static inline void bios_dap_buffer(disk_address_packet *p, void *buf, bios_u32 size) {
    bios_size a       = (bios_size)buf;
    p->size           = buf && (bios_far(buf, size) != 0 || size <= BIOS_LOW_BUF_SIZE) ? 16 : 0;
    p->reserved       = BIOS_DAP_LINEAR;
    p->buffer_offset  = (bios_u16)a;
    p->buffer_segment = (bios_u16)(a >> 16);
}

/* `q`, a copy of the caller's packet, made ready for the call in r: a
 * linear buffer as a far pointer (bios_buffer, which also sets ES, unused
 * by the extended calls), the packet itself in DS:SI (bios_packet). False
 * when either cannot be placed. */
static inline bool bios_dap(bios_regs &r, disk_address_packet *q) {
    if (q->size != 16) {
        return false;
    }
    if (q->reserved == BIOS_DAP_LINEAR) {
        bios_u32 off = 0;
        void    *buf = (void *)(bios_size)((bios_u32)q->buffer_segment << 16 | q->buffer_offset);
        if (!bios_buffer(r, off, buf, (bios_u32)q->count * 512)) {
            return false;
        }
        q->buffer_segment = r.es;
        q->buffer_offset  = (bios_u16)off;
        q->reserved       = 0;
    }
    return bios_packet(r, r.esi, q, sizeof(*q));
}
#endif

/* int 13h AH=48h: the result buffer, EDD 1.x part. `size` is set by the
 * caller to the buffer's size (26) before the call. */
struct drive_parameters {
    bios_u16 size;
    bios_u16 flags;
    bios_u32 cylinders;
    bios_u32 heads;
    bios_u32 sectors_per_track;
    bios_u64 sectors;
    bios_u16 bytes_per_sector;
};
static_assert(sizeof(drive_parameters) == 26);

/* VBE function 00h. A caller that wants VBE 2.0+ fields writes "VBE2" into
 * `signature` first; the BIOS answers "VESA". The four pointer fields are
 * real-mode far pointers (offset in the low word, segment in the high). */
struct vbe_info_block {
    bios_u8  signature[4];
    bios_u16 version; /* BCD: 0x0300 is 3.0 */
    bios_u32 oem_string;
    bios_u32 capabilities;
    bios_u32 video_modes; /* a list of u16 mode numbers ended by 0xFFFF */
    bios_u16 total_memory; /* in 64 KiB blocks */
    bios_u16 oem_software_rev;
    bios_u32 oem_vendor_name;
    bios_u32 oem_product_name;
    bios_u32 oem_product_rev;
    bios_u8  reserved[222];
    bios_u8  oem_data[256];
};
static_assert(sizeof(vbe_info_block) == 512);

/* VBE function 01h. */
struct vbe_mode_info_block {
    bios_u16 mode_attributes;
    bios_u8  win_a_attributes;
    bios_u8  win_b_attributes;
    bios_u16 win_granularity;
    bios_u16 win_size;
    bios_u16 win_a_segment;
    bios_u16 win_b_segment;
    bios_u32 win_func_ptr;
    bios_u16 bytes_per_scan_line;
    /* VBE 1.2 */
    bios_u16 x_resolution;
    bios_u16 y_resolution;
    bios_u8  x_char_size;
    bios_u8  y_char_size;
    bios_u8  number_of_planes;
    bios_u8  bits_per_pixel;
    bios_u8  number_of_banks;
    bios_u8  memory_model;
    bios_u8  bank_size;
    bios_u8  number_of_image_pages;
    bios_u8  reserved1;
    bios_u8  red_mask_size;
    bios_u8  red_field_position;
    bios_u8  green_mask_size;
    bios_u8  green_field_position;
    bios_u8  blue_mask_size;
    bios_u8  blue_field_position;
    bios_u8  rsvd_mask_size;
    bios_u8  rsvd_field_position;
    bios_u8  direct_color_mode_info;
    /* VBE 2.0 */
    bios_u32 phys_base_ptr; /* the linear framebuffer's physical address */
    bios_u32 reserved2;
    bios_u16 reserved3;
    /* VBE 3.0 */
    bios_u16 lin_bytes_per_scan_line;
    bios_u8  bnk_number_of_image_pages;
    bios_u8  lin_number_of_image_pages;
    bios_u8  lin_red_mask_size;
    bios_u8  lin_red_field_position;
    bios_u8  lin_green_mask_size;
    bios_u8  lin_green_field_position;
    bios_u8  lin_blue_mask_size;
    bios_u8  lin_blue_field_position;
    bios_u8  lin_rsvd_mask_size;
    bios_u8  lin_rsvd_field_position;
    bios_u32 max_pixel_clock;
    bios_u8  reserved4[190];
};
static_assert(sizeof(vbe_mode_info_block) == 256);
static_assert(__builtin_offsetof(vbe_mode_info_block, phys_base_ptr) == 0x28);

/* The BIOS data area, at physical 0x400 (0040:0000). */
struct bios_data_area {
    bios_u16 com_ports[4];        /* 0x00: I/O base of COM1..COM4, 0 = absent */
    bios_u16 lpt_ports[3];        /* 0x08: I/O base of LPT1..LPT3 */
    bios_u16 ebda_segment;        /* 0x0E: segment of the extended BIOS data area */
    bios_u16 equipment;           /* 0x10: the int 11h equipment word */
    bios_u8  reserved1;           /* 0x12 */
    bios_u16 memory_size_kb;      /* 0x13: conventional memory, the int 12h value */
    bios_u16 reserved2;           /* 0x15 */
    bios_u8  keyboard_flags[2];   /* 0x17: shift state, the int 16h AH=02h/12h bytes */
    bios_u8  alt_keypad;          /* 0x19 */
    bios_u16 kbd_buffer_head;     /* 0x1A: offsets from segment 0x40 */
    bios_u16 kbd_buffer_tail;     /* 0x1C */
    bios_u8  kbd_buffer[32];      /* 0x1E */
    bios_u8  floppy_recalibrate;  /* 0x3E */
    bios_u8  floppy_motor;        /* 0x3F */
    bios_u8  floppy_motor_timeout; /* 0x40 */
    bios_u8  floppy_status;       /* 0x41 */
    bios_u8  floppy_controller_status[7]; /* 0x42 */
    bios_u8  video_mode;          /* 0x49 */
    bios_u16 video_columns;       /* 0x4A */
    bios_u16 video_page_size;     /* 0x4C */
    bios_u16 video_page_offset;   /* 0x4E */
    bios_u16 cursor_position[8];  /* 0x50: per page, column in the low byte, row in the high */
    bios_u16 cursor_shape;        /* 0x60 */
    bios_u8  active_page;         /* 0x62 */
    bios_u16 crtc_port;           /* 0x63: 0x3D4 colour, 0x3B4 monochrome */
    bios_u8  crt_mode_control;    /* 0x65 */
    bios_u8  crt_palette;         /* 0x66 */
    bios_u8  reserved3[5];        /* 0x67 */
    bios_u32 timer_ticks;         /* 0x6C: ticks since midnight, about 18.2 a second */
    bios_u8  timer_overflow;      /* 0x70 */
    bios_u8  break_flag;          /* 0x71 */
    bios_u16 reset_flag;          /* 0x72: 0x1234 asks for a warm boot */
    bios_u8  hard_disk_status;    /* 0x74 */
    bios_u8  hard_disk_count;     /* 0x75 */
    bios_u8  hard_disk_control;   /* 0x76 */
    bios_u8  hard_disk_port_offset; /* 0x77 */
    bios_u8  lpt_timeout[4];      /* 0x78 */
    bios_u8  com_timeout[4];      /* 0x7C */
    bios_u16 kbd_buffer_start;    /* 0x80 */
    bios_u16 kbd_buffer_end;      /* 0x82 */
    bios_u8  video_rows_minus_one; /* 0x84 */
    bios_u16 char_height;         /* 0x85 */
    bios_u8  video_control;       /* 0x87 */
    bios_u8  video_switches;      /* 0x88 */
};
static_assert(__builtin_offsetof(bios_data_area, video_mode) == 0x49);
static_assert(__builtin_offsetof(bios_data_area, timer_ticks) == 0x6C);
static_assert(sizeof(bios_data_area) == 0x89);

#pragma pack(pop)

} /* namespace os */

/* The runtime's console (x86_rt.c, linked into every x86 program with no
 * OS): COM1 and port 0xE9, "\n" as "\r\n"; its first call sets COM1 up. */
extern "C" void os_x86_say(const unsigned char *msg, os::bios_size len);
