/* --- The Kairo Project ----------------- Lib/os/include/legacy_start.cc --- *
 *
 *   The start code of an x86 program with no OS (BIOS), between the image's
 *   own start (Linker/API/Flavor/Image.k) and main:
 *
 *     0. on 32-bit x86, SSE on (CR0.EM clear, CR0.MP, CR4.OSFXSR and
 *        OSXMMEXCPT set): the prelude's f16 and bf16 have the program
 *        built with SSE2, and an SSE instruction faults until this ran;
 *     1. the float environment (float_env.h) and the fault vectors
 *        (x86_rt.c), in protected and long mode;
 *     2. the heap: StaticHeap gets the usable ranges of the memory map,
 *        each cut to what lies above the image and below what the code can
 *        address. The map is the one a stage in real mode collected:
 *          - 16-bit code is that stage itself and walks E820 (int 15h); the
 *            image's code segment enters unreal mode before this runs, so
 *            the heap reaches up to 4 GiB once A20 is on, 1 MiB without;
 *          - 32-bit code entered by a Multiboot or Multiboot2 loader reads
 *            the loader's map (its EAX and EBX, passed here by the image's
 *            start code); memory under the loader's own structures and
 *            modules stays theirs;
 *          - 64-bit code reads the same map when it is entered with the
 *            Multiboot magic and information address as its two arguments,
 *            by a stage that entered long mode with the low 4 GiB mapped one
 *            to one;
 *          - anything else starts with the static buffer alone.
 *     3. the static constructors (.init_array), since no loader runs them;
 *     4. main, with the arguments of the loader's command line (args.h,
 *        copied before step 2; argument 0 alone without one) and envp null,
 *        whose status is returned to the image's start code.
 *
 *   It also keeps the boot drive (legacy.hh): DL at the entry of 16-bit
 *   code, else the Multiboot loader's boot device.
 *
 *   Linked when the entry is the default one. A program that names its own
 *   entry (--entry) gets none of this: its heap is the static buffer. Nor
 *   does a --freestanding one, which has no heap and enters at free_start.c.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>

#include "args.h"
#include "float_env.h"
#include "legacy.hh"
#include "start_tls.h"
#include "vector_units.h"
#if defined(__kairo_env_code16__)
#include "arch_x86.hh"
#endif

extern "C" {
bool kairo_static_heap_add_region(unsigned char *ptr, size_t len) noexcept;
void os_x86_faults_install(void) noexcept;
void os_thread_boot(void) noexcept;
void os_thread_shutdown(void) noexcept;
/* the program's main; C++ does not let code name `main` itself */
int os_legacy_main(int, char **, char **) noexcept __asm__("main");
int os_legacy_start_c(uint32_t magic, uint32_t info) noexcept __attribute__((used));

/* the end of the image (the linker script or lld defines it): .bss
 * included, except in a 16-bit flat image, whose .bss lies below it */
extern char _end[];

/* The boot drive and partition (legacy.hh), 0xFF until the start code
 * learns them. Weak: a boot sector's linker script places its own
 * __boot_drive. */
__attribute__((weak)) os::bios_u8 __boot_drive     = 0xFF;
__attribute__((weak)) os::bios_u8 __boot_partition = 0xFF;


#if defined(__i386__) && !defined(__kairo_env_code16__)
/* Whether 32-bit code may call the BIOS (legacy_rt.c's thunk): the
 * Multiboot loader named a BIOS boot drive and passed no EFI system table.
 * GRUB names the drive only when the BIOS booted it, QEMU's loader runs
 * after SeaBIOS; an image entered any other way does not know. */
os::bios_u8 os_bios_booted;
#endif

#if defined(__kairo_env_code16__)
/* The page the scheduler (thread_rt.c) starts other cores from: kept out
 * of the heap (map) while the image may reach 128 KiB from 0x7E00, and
 * below the EBDA. */
extern const uint32_t os_ap16_page;
const uint32_t        os_ap16_page = 0x70000;
#endif
}

namespace {

/* the map, copied before any of it goes to the heap: the heap writes into
 * the ranges it gets, and a loader's map may sit in one of them */
struct range {
    uint64_t base;
    uint64_t len;
};
constexpr int MAX_RANGES = 32;
range         ranges[MAX_RANGES];
int           count;

void keep(uint64_t base, uint64_t len) {
    if (count < MAX_RANGES && len) {
        ranges[count++] = {base, len};
    }
}

/* the ranges, cut to [floor, ceil), to the heap */
void give(uint64_t floor, uint64_t ceil) {
    for (int i = 0; i < count; ++i) {
        uint64_t lo = ranges[i].base;
        uint64_t hi = lo + ranges[i].len < lo ? ~(uint64_t)0 : lo + ranges[i].len;
        lo          = lo < floor ? floor : lo;
        hi          = hi > ceil ? ceil : hi;
        if (hi > lo) {
            kairo_static_heap_add_region(reinterpret_cast<unsigned char *>(static_cast<uintptr_t>(lo)), static_cast<size_t>(hi - lo));
        }
    }
}

uint64_t past(uint64_t floor, uint64_t end) { return end > floor ? end : floor; }

/* A loader's boot device: the BIOS drive and the top-level partition, 0xFF
 * for either when it gave none */
void boot_device(uint32_t drive, uint32_t part) {
    os::__boot_drive     = drive <= 0xFF ? static_cast<os::bios_u8>(drive) : 0xFF;
    os::__boot_partition = part <= 0xFF ? static_cast<os::bios_u8>(part) : 0xFF;
}

#if defined(__kairo_env_code16__)

/* A20 decides whether an address past 1 MiB is its own or wraps onto the
 * first one: a write 1 MiB above the probe lands on it while A20 is off. */
volatile uint32_t a20_probe;

bool a20_on() {
    volatile uint32_t *alias = reinterpret_cast<volatile uint32_t *>(reinterpret_cast<uintptr_t>(&a20_probe) + 0x100000);
    a20_probe                = 0x4B413230;
    *alias                   = ~0x4B413230u;
    return a20_probe == 0x4B413230;
}

/* Waits until the 8042 keyboard controller takes a byte: its input buffer
 * (status bit 1) empty, with what it holds for the CPU (bit 0) read away.
 * Gives up after a while: a machine with no 8042 answers 0xFF forever. */
void kbc_ready() {
    for (uint32_t i = 0; i < 0x10000; ++i) {
        uint8_t s = os::arch::x86::port_in8(0x64);
        if (s & 1) {
            os::arch::x86::port_in8(0x60);
        } else if (!(s & 2)) {
            return;
        }
    }
}

/* A20 on: the BIOS's call (int 15h AX=2401h), then the fast gate (port
 * 92h, bit 1; bit 0 would reset the machine), then the 8042's output port
 * (command D1h, then the port's value, A20 in bit 1), which a machine with
 * neither has. The 8042 may take a while to switch it. */
bool a20() {
    if (a20_on()) {
        return true;
    }
    os::bios_regs r = os::bios_call(0x2401);
    os::int15(r);
    if (a20_on()) {
        return true;
    }
    os::arch::x86::port_out8(0x92, static_cast<uint8_t>((os::arch::x86::port_in8(0x92) | 2) & ~1));
    if (a20_on()) {
        return true;
    }
    kbc_ready();
    os::arch::x86::port_out8(0x64, 0xD1);
    kbc_ready();
    os::arch::x86::port_out8(0x60, 0xDF);
    kbc_ready();
    for (uint32_t i = 0; i < 0x10000; ++i) {
        if (a20_on()) {
            return true;
        }
    }
    return false;
}

void map() {
    os::e820_entry e;
    os::bios_u32   next = 0;
    do {
        if (os::e820_next(&e, &next) == 0) {
            break;
        }
        if (e.kind == 1 && (e.attributes & 1)) {
            keep(e.base, e.length);
        }
    } while (next != 0);
    /* from 64 KiB up: under it, past the image, are thread stacks (thread_rt.c's
     * os_low_alloc), which real mode keeps in the first 64 KiB */
    uint64_t floor = past(reinterpret_cast<uintptr_t>(_end), 0x10000);
    give(floor, os_ap16_page);
    give(past(floor, os_ap16_page + 4096), a20() ? static_cast<uint64_t>(1) << 32 : 0x100000);
}

#else

constexpr uint32_t MB1_MAGIC = 0x2BADB002;
constexpr uint32_t MB2_MAGIC = 0x36D76289;

uint32_t u32(uint32_t at) { return *reinterpret_cast<const uint32_t *>(static_cast<uintptr_t>(at)); }
uint64_t u64(uint32_t at) { return u32(at) | static_cast<uint64_t>(u32(at + 4)) << 32; }

uint32_t cstr_end(uint32_t at) {
    while (*reinterpret_cast<const char *>(static_cast<uintptr_t>(at))) {
        ++at;
    }
    return at + 1;
}

/* Multiboot 1: flags, the boot device at 12 (bit 1: drive in the top byte,
 * then the top-level partition), mods at 20/24 (bit 3), cmdline at 16
 * (bit 2), the map at 44/48 (bit 6), entries {size, base, len, type} each
 * `size` + 4 bytes long. */
uint64_t map_mb1(uint32_t info) {
    uint32_t flags = u32(info);
    if (flags & (1 << 1)) {
        boot_device(u32(info + 12) >> 24, (u32(info + 12) >> 16) & 0xFF);
#if defined(__i386__)
        os_bios_booted = os::__boot_drive != 0xFF;
#endif
    }
    uint64_t floor = past(reinterpret_cast<uintptr_t>(_end), info + 120);
    if (flags & (1 << 2)) {
        floor = past(floor, cstr_end(u32(info + 16)));
    }
    if (flags & (1 << 3)) {
        uint32_t n = u32(info + 20), at = u32(info + 24);
        floor      = past(floor, at + 16 * n);
        for (uint32_t i = 0; i < n; ++i) {
            floor = past(floor, u32(at + 16 * i + 4));
        }
    }
    if (flags & (1 << 6)) {
        uint32_t len = u32(info + 44), at = u32(info + 48);
        floor        = past(floor, at + len);
        for (uint32_t p = at; p < at + len; p += u32(p) + 4) {
            if (u32(p + 20) == 1) {
                keep(u64(p + 4), u64(p + 12));
            }
        }
    }
    return floor;
}

/* Multiboot2: total size, then tags {type, size} on 8-byte boundaries;
 * 3 a module {start, end, string}, 5 the BIOS boot device {drive,
 * partition, sub-partition}, 6 the map {entry size, version, then entries
 * {base, len, type, reserved}}, 0 the end. */
uint64_t map_mb2(uint32_t info) {
    uint64_t floor = past(reinterpret_cast<uintptr_t>(_end), info + u32(info));
    bool     bios = false, efi = false;
    for (uint32_t t = info + 8; u32(t) != 0; t += (u32(t + 4) + 7) & ~7u) {
        if (u32(t) == 3) {
            floor = past(floor, u32(t + 12));
        } else if (u32(t) == 5) {
            boot_device(u32(t + 8), u32(t + 12));
            bios = os::__boot_drive != 0xFF;
        } else if (u32(t) == 11 || u32(t) == 12) {
            efi = true; /* the EFI 32-bit or 64-bit system table */
        } else if (u32(t) == 6) {
            uint32_t esize = u32(t + 8);
            for (uint32_t p = t + 16; esize && p + esize <= t + u32(t + 4); p += esize) {
                if (u32(p + 16) == 1) {
                    keep(u64(p), u64(p + 8));
                }
            }
        }
    }
#if defined(__i386__)
    os_bios_booted = bios && !efi;
#else
    (void)bios;
    (void)efi;
#endif
    return floor;
}

void map(uint32_t magic, uint32_t info) {
    uint64_t floor;
    if (magic == MB1_MAGIC) {
        floor = map_mb1(info);
    } else if (magic == MB2_MAGIC) {
        floor = map_mb2(info);
    } else {
        return;
    }
    if (reinterpret_cast<uintptr_t>(_end) < 0x100000) {
        /* the page the scheduler (thread_rt.c) starts other cores from */
        floor = past(floor, ((reinterpret_cast<uintptr_t>(_end) + 4095) & ~static_cast<uintptr_t>(4095)) + 4096);
    }
    give(floor, static_cast<uint64_t>(1) << 32);
}

#endif

} // namespace

#if defined(__i386__)
/* os_legacy_start: SSE on, then the C half with the arguments as they came.
 * In assembly, since compiled code may use SSE anywhere. The same text
 * serves 16-bit code, where the assembler adds the operand-size prefixes. */
__asm__(".text\n"
        ".globl os_legacy_start\n"
        "os_legacy_start:\n"
#if defined(__kairo_env_code16__)
        /* the boot drive, which whoever entered left in DL as the BIOS
         * does for a boot sector (DS is 0, legacy.hh) */
        "  movb %dl, __boot_drive\n"
#endif
        OS_X86_SSE_ON
        "  jmp os_legacy_start_c\n");
#else
extern "C" int os_legacy_start(uint32_t magic, uint32_t info) noexcept { return os_legacy_start_c(magic, info); }
#endif

extern "C" int os_legacy_start_c(uint32_t magic, uint32_t info) noexcept {
    os_float_env_default();
    os_x86_faults_install();
#if defined(__kairo_env_code16__)
    (void)magic;
    (void)info;
    map();
#else
    /* command line copied before the heap gets any memory */
    os_args_multiboot(&os_args_table, magic, info);
    map(magic, info);
#endif
    os_thread_boot();
    os_run_ctors();
    int status = os_legacy_main(os_args_count(), os_args_vector(), nullptr);
    /* every other thread stops with main */
    os_thread_shutdown();
    return status;
}
