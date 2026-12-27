/// --- The Kairo Project --------------------------- API/Flavor/Image.k --- ///
///
///   The linker scripts behind --image, for targets with no OS:
///
///     flat         a flat binary at --image-base. Its first bytes jump to
///                  the entry, so whoever loads it starts at byte 0. For 32-
///                  and 64-bit code .bss is part of the file, as zeros:
///                  nothing else would clear it. 16-bit code gets a code
///                  segment of its own, start code that clears a .bss lying
///                  below the image, and unreal mode (_flat16). 16-bit code
///                  with the library takes this script with no --image too,
///                  and the output stays the ELF (LinkerOptions::flat16).
///     boot-sector  a 512-byte flat binary at 0x7C00, 0xAA55 in its last two
///                  bytes, for 16-bit code. Start code runs before the entry.
///     multiboot2   an ELF at 1 MiB whose first bytes are a Multiboot2
///                  header and then a Multiboot header, so a loader of either
///                  version boots it (QEMU's -kernel speaks the first), for
///                  32-bit code, and for 64-bit code behind a 32-bit entry
///                  that enters long mode (the os layer's multiboot64.c).
///                  Start code runs before the entry.
///     virt         an ELF in the RAM of QEMU's virt board, for aarch64 and
///                  riscv64 (-kernel): at 0x40200000, above the device tree
///                  QEMU puts at the base of RAM for a bare-metal image, or
///                  at 0x80200000, where an SBI firmware (QEMU's default,
///                  OpenSBI) jumps. Start code runs before the entry.
///
///   The start code is machine code spelled as BYTE/SHORT/LONG: the link has
///   no assembler, and it must sit at a fixed place ahead of every object.
///
///   Every image keeps the static constructors (.init_array) between
///   __init_array_start and __init_array_end, and defines _end past its last
///   byte, for the os layer's start code (Lib/os/include/legacy_start.cc).
///   The TLS template is .tdata and .tbss, output sections of their own so
///   lld makes a PT_TLS of them and resolves TP-relative offsets; the link
///   names their bounds for the os layer's start code (tls_bounds), and an
///   image whose start code has no scheduler gets the main thread's block
///   at the end of its .bss (tls_block).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import API::LinkABI::abi_note_section_name
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::Text::LinkText

pub class ImageScript {
    /// Whether `kind` is written by lld as a raw binary instead of an ELF.
    pub static fn is_binary(const kind: string) -> bool {
        return kind == "flat" || kind == "boot-sector"
    }

    /// Whether the script puts the code at addresses the statics also have
    /// (a segment of its own, _flat16): lld must not check the overlap.
    pub static fn split_code(const kind: string, code16: bool) -> bool {
        return kind == "flat" && code16
    }

    /// The script for `kind`, or "" with an error in `msgs`. `arch` is the
    /// canonical arch (i386, x86_64), `code16` the triple's code16
    /// environment, `base` --image-base ("" = the kind's default), `stack`
    /// the --stack-size in bytes of a kind whose script reserves the stack
    /// (multiboot2 on i386, virt): 0 keeps the script's own size. `blk`:
    /// the image's .bss also holds the main thread's TLS block (tls_block).
    pub static fn text(const kind:  string,
                       const arch:  string,
                       code16:      bool,
                       const entry: string,
                       const base:  string,
                       stack:       i32,
                       blk:         bool,
                       @inout msgs: [LinkMessage]) -> string {
        var e = if (entry.is_empty()) => ("main") else => entry.copy()
        if kind == "virt" {
            if !base.is_empty() {
                ImageScript::_err(
                    &msgs,
                    "--image-base applies to --image=flat; a virt image has a fixed address",
                )

                return ""
            }

            if arch == "aarch64" {
                return ImageScript::_virt_aarch64(e, stack, blk)
            }

            if arch == "riscv64" {
                return ImageScript::_virt_riscv64(e, stack, blk)
            }

            ImageScript::_err(
                &msgs,
                f"--image=virt is for aarch64 and riscv64 targets with no OS, and the target's arch is {arch}",
            )

            return ""
        }

        if arch != "i386" && arch != "x86_64" {
            ImageScript::_err(
                &msgs,
                f"--image={kind} is for x86 targets with no OS, and the target's arch is {arch}",
            )

            return ""
        }

        if kind == "flat" {
            if ImageScript::split_code(kind, code16) {
                return ImageScript::_flat16(
                    if (base.is_empty()) => ("0x7E00") else => base.copy(),
                    e,
                    blk,
                )
            }

            return ImageScript::_flat(
                if (base.is_empty()) => ("0x100000") else => base.copy(),
                e,
                blk,
            )
        }

        if !base.is_empty() {
            ImageScript::_err(
                &msgs,
                f"--image-base applies to --image=flat; a {kind} image has a fixed address",
            )

            return ""
        }

        if kind == "boot-sector" {
            if !code16 {
                ImageScript::_err(
                    &msgs,
                    "--image=boot-sector needs 16-bit code: the BIOS starts a boot sector in real mode; use --target=i686-unknown-none-code16",
                )

                return ""
            }

            return ImageScript::_boot_sector(e, blk)
        }

        if kind == "multiboot2" {
            if code16 {
                ImageScript::_err(
                    &msgs,
                    "--image=multiboot2 needs 32-bit or 64-bit code: a Multiboot2 loader enters the kernel in 32-bit protected mode; use --target=i686-unknown-none-elf or x86_64-unknown-none-elf",
                )

                return ""
            }

            if arch == "x86_64" {
                return ImageScript::_multiboot2_64(e, blk)
            }

            return ImageScript::_multiboot2(e, stack, blk)
        }

        ImageScript::_err(
            &msgs,
            f"unknown --image '{kind}'; expected flat, boot-sector or multiboot2 (x86), or virt (aarch64, riscv64)",
        )

        return ""
    }

    priv static fn _err(@inout msgs: [LinkMessage], const text: string) {
        msgs.push(LinkDiag::make(LinkSeverity::Error, text))
    }

    // The TLS template: initialized part, then the zero-filled one, which
    // takes no room in the image.
    priv static fn _tls() -> string {
        return "  .tdata : { *(.tdata .tdata.*) }\n  .tbss : { *(.tbss .tbss.*) }\n"
    }

    // The template's bounds and its alignment, over the output sections
    // _tls lays out (or lld's default layout does).
    priv static fn _tls_start() -> string {
        return "ADDR(.tdata)"
    }

    priv static fn _tls_end() -> string {
        return "ADDR(.tbss)+SIZEOF(.tbss)"
    }

    priv static fn _tls_align() -> string {
        return "MAX(ALIGNOF(.tdata),ALIGNOF(.tbss))"
    }

    /// The --defsym words naming the TLS template's bounds for the os
    /// layer's start code and scheduler (start_tls.h) on an ELF link: an
    /// image has no program headers to read PT_TLS from at run time. The
    /// start code keeps .tdata and .tbss in every link it joins, so ADDR and
    /// SIZEOF resolve.
    pub static fn tls_bounds() -> [string] {
        var o: [string]
        for const *a in ImageScript::_tls_symbols() {
            o.push("--defsym=" + a->copy())
        }

        return o
    }

    /// tls_bounds for a link with no start code, where the scheduler may
    /// stay in the Kairo library, unused, and leave no template to measure:
    /// each bound is defined only if something refers to it.
    pub static fn tls_bounds_script() -> string {
        var s = ""
        for const *a in ImageScript::_tls_symbols() {
            s += "PROVIDE(" + a->copy() + ");\n"
        }

        return s
    }

    priv static fn _tls_symbols() -> [string] {
        var o: [string]
        o.push("__kairo_tls_start=" + ImageScript::_tls_start())
        o.push("__kairo_tls_data_end=ADDR(.tdata)+SIZEOF(.tdata)")
        o.push("__kairo_tls_end=" + ImageScript::_tls_end())
        o.push("__kairo_tls_align=" + ImageScript::_tls_align())
        return o
    }

    /// The main thread's TLS block, as statements inside an output section,
    /// for start code with no scheduler to allocate one (free_start.c, and
    /// uefi_rt.c under --freestanding): __kairo_tls_block to
    /// __kairo_tls_block_end, round_up(memsz, A) + 2 * A + 32 bytes aligned
    /// to A = max(the template's alignment, 16). That holds the copy and
    /// what the thread register points at on every layout start_tls.h
    /// knows: aarch64's TCB and the pad that keeps the copy congruent to the
    /// template take 2 * A when A > 32. Nothing needs it zeroed.
    pub static fn tls_block() -> string {
        var a = "MAX(" + ImageScript::_tls_align() + ",16)"
        var m = "(" + ImageScript::_tls_end() + "-" + ImageScript::_tls_start() + ")"
        return ". = ALIGN(" + a + "); __kairo_tls_block = .; . += ALIGN(" + m + "," + a + ")+2*" + a + "+32; __kairo_tls_block_end = .;"
    }

    /// tls_block as a script of its own, for a link with no --image: after
    /// the .bss of lld's default layout or of the --linker-script.
    pub static fn tls_block_script() -> string {
        return "SECTIONS {\n  .kairo_tls_block (NOLOAD) : { " + ImageScript::tls_block() + " }\n} INSERT AFTER .bss;\n"
    }

    // A script's zero-filled statics, then the main thread's block when the
    // image reserves one (tls_block).
    priv static fn _bss(blk: bool) -> string {
        var s = "*(.bss .bss.* COMMON)"
        return if (blk) => (s + " " + ImageScript::tls_block()) else => s
    }

    // The stack a script reserves: --stack-size when given, else `own`.
    priv static fn _stack(stack: i32, own: u64) -> string {
        return LinkText::hex(if (stack > 0) => (stack as u64) else => own)
    }

    // The constructors, highest priority first, bounded for the start code.
    priv static fn _init_array() -> string {
        return "    __init_array_start = .;\n    KEEP(*(SORT_BY_INIT_PRIORITY(.init_array.*))) KEEP(*(.init_array))\n    __init_array_end = .;\n"
    }

    // What no loader reads (notes, unwind tables, debug info) is dropped, or
    // lld appends it as orphan sections: to the file of a raw binary, and
    // ahead of a Multiboot2 header. `debug` keeps the debug info, for a
    // layout whose output can stay an ELF: it has no load address, so
    // FlatImage leaves it out of a raw binary. _end is where the image ends
    // (the start code keeps the heap above it): .bss included, as lld's
    // default layout defines it, unless the script set it first, as _flat16
    // does, whose .bss lies below the image
    priv static fn _discard(debug: bool = false) -> string {
        var dbg = if (debug) => ("") else => "*(.debug*) "
        return "  PROVIDE(_end = .);\n  /DISCARD/ : { *(.note*) *(.comment*) *(.eh_frame*) " + dbg + "*(" + abi_note_section_name() + ") }\n}\n"
    }

    priv static fn _flat(const at: string, const entry: string, blk: bool) -> string {
        var s = "ENTRY(__kairo_start)\nSECTIONS {\n  . = " + at + ";\n  .image : {\n    __kairo_start = .;\n"
        s += "    BYTE(0xE9) LONG(" + entry + " - __kairo_text)\n" // jmp entry
        s += "    __kairo_text = .;\n"
        s += "    *(.text .text.*) *(.rodata .rodata.*) *(.data .data.*)\n"
        s += ImageScript::_init_array()
        s += "    " + ImageScript::_bss(blk) + "\n  }\n"
        // The compiler's panic-site table, an output section of its own so
        // lld still defines its __start_ and __stop_ bounds; left an orphan,
        // lld places it ahead of .image, and byte 0 is no longer the jump.
        s += "  __kairo_panic_sites : { KEEP(*(__kairo_panic_sites)) }\n"
        s += ImageScript::_tls()
        return s + ImageScript::_discard()
    }

    // A flat image of 16-bit code. LLVM's 16-bit code names a static by a
    // 16-bit address (R_386_16) and jumps with 16-bit offsets, which clear
    // EIP's high half, and real mode's interrupts save IP alone: the statics
    // must lie below 64 KiB of DS = 0, and the code runs in a 64 KiB window
    // of CS. So the code gets a segment of its own: its addresses start at
    // 0, it is loaded right after the initialized statics, and CS is that
    // paragraph. The file is the memory image from the base to the end of
    // the code, and bytes 3 to 6, after the first jump, are its size, for a
    // loader that reads it in more than one segment. The zero-initialized
    // statics take no room in it: they lie low, from 0x500, under the stack,
    // whose top is the base or 0x7C00 (where a boot sector's is), whichever
    // is lower; at least 8 KiB of stack is left.
    //
    // The start code makes DS, ES and SS 0, sets the stack, clears .bss and
    // jumps to the code segment's first byte, which calls __kairo_unreal and
    // calls the entry with interrupts on and DL as it came (the start code's
    // boot drive); a return halts.
    //
    // __kairo_unreal, a 16-bit near call that keeps every register and IF,
    // loads DS, ES, FS, GS and SS from a data descriptor with a 4 GiB limit
    // in protected mode and goes back to real mode, where they keep that
    // limit (unreal mode), so data reaches past 64 KiB. Its B bit is 0: the
    // stack stays 16-bit, as real mode's interrupts push with SP. NMIs are
    // masked across the round trip (port 70h, bit 7): one taken with PE on
    // would index a real-mode IVT as an IDT. It unmasks them after, with
    // CMOS register 0Dh selected, so it must not run while the program
    // keeps NMIs masked itself. The BIOS stub calls it again after every
    // BIOS call (Lib/os/include/legacy.hh).
    priv static fn _flat16(const at: string, const entry: string, blk: bool) -> string {
        var s = "ENTRY(__kairo_start)\nSECTIONS {\n  . = " + at + ";\n  .image : {\n    __kairo_start = .;\n"
        s += "    BYTE(0xE9) SHORT(4) LONG(_end - __kairo_start)\n" // jmp over the size
        s += "    BYTE(0xFA)\n" // cli
        s += "    BYTE(0x31) BYTE(0xC0)\n" // xor ax, ax
        s += "    BYTE(0x8E) BYTE(0xD8) BYTE(0x8E) BYTE(0xC0) BYTE(0x8E) BYTE(0xD0)\n" // mov ds/es/ss, ax
        s += "    BYTE(0x66) BYTE(0xBC) LONG(__kairo_stack_top)\n" // mov esp, top
        s += "    BYTE(0xFC) BYTE(0xBF) SHORT(__bss_start) BYTE(0xB9) SHORT(__bss_end - __bss_start) BYTE(0xF3) BYTE(0xAA)\n" // cld; mov di; mov cx; rep stosb
        s += "    BYTE(0xEA) SHORT(0) SHORT(__kairo_cs)\n" // jmp far to the code
        s += "    *(.rodata .rodata.*) *(.data .data.*)\n"
        s += ImageScript::_init_array()
        s += "    *(.fini_array .fini_array.*)\n"
        // __kairo_unreal's GDT: null, then data at 0 with a 4 GiB limit (G=1, B=0)
        s += "    . = ALIGN(8);\n    __kairo_gdt = .;\n    LONG(0) LONG(0) LONG(0x0000FFFF) LONG(0x008F9200)\n"
        s += "    __kairo_gdtr = .;\n    SHORT(15) LONG(__kairo_gdt)\n  }\n"
        s += "  __kairo_panic_sites : { KEEP(*(__kairo_panic_sites)) }\n"
        s += ImageScript::_tls()
        s += "  __kairo_code = ALIGN(16);\n"
        s += "  ASSERT(__kairo_code <= 0x10000, \"16-bit code's statics do not fit below 64 KiB\")\n"
        s += "  __kairo_cs = __kairo_code >> 4;\n"
        s += "  .code16 0 : AT(__kairo_code) {\n"
        s += "    BYTE(0xE8) SHORT(__kairo_unreal - __kairo_on)\n"           // call __kairo_unreal
        s += "    __kairo_on = .;\n    BYTE(0xFB)\n"                         // sti
        s += "    BYTE(0x66) BYTE(0xE8) LONG(" + entry + " - __kairo_ret)\n" // calll entry
        s += "    __kairo_ret = .;\n"
        s += "    BYTE(0xF4) BYTE(0xEB) BYTE(0xFD)\n" // hlt; jmp back to it
        s += "    __kairo_unreal = .;\n"
        s += "    BYTE(0x9C) BYTE(0xFA) BYTE(0x66) BYTE(0x50)\n" // pushf; cli; push eax
        s += "    BYTE(0x1E) BYTE(0x06) BYTE(0x0F) BYTE(0xA0) BYTE(0x0F) BYTE(0xA8) BYTE(0x16)\n" // push ds, es, fs, gs, ss
        s += "    BYTE(0xB0) BYTE(0x8D) BYTE(0xE6) BYTE(0x70)\n" // NMI off: mov al, 8Dh; out 70h, al
        s += "    BYTE(0x0F) BYTE(0x01) BYTE(0x16) SHORT(__kairo_gdtr)\n" // lgdt [gdtr]
        s += "    BYTE(0x0F) BYTE(0x20) BYTE(0xC0) BYTE(0x0C) BYTE(0x01) BYTE(0x0F) BYTE(0x22) BYTE(0xC0) BYTE(0xEB) BYTE(0x00)\n" // CR0.PE on; jmp $+2
        s += "    BYTE(0xB8) SHORT(8)\n" // mov ax, 8
        s += "    BYTE(0x8E) BYTE(0xD8) BYTE(0x8E) BYTE(0xC0) BYTE(0x8E) BYTE(0xE0) BYTE(0x8E) BYTE(0xE8) BYTE(0x8E) BYTE(0xD0)\n" // mov ds/es/fs/gs/ss, ax
        s += "    BYTE(0x0F) BYTE(0x20) BYTE(0xC0) BYTE(0x24) BYTE(0xFE) BYTE(0x0F) BYTE(0x22) BYTE(0xC0) BYTE(0xEB) BYTE(0x00)\n" // CR0.PE off; jmp $+2
        s += "    BYTE(0xB0) BYTE(0x0D) BYTE(0xE6) BYTE(0x70)\n" // NMI on: mov al, 0Dh; out 70h, al
        s += "    BYTE(0x17) BYTE(0x0F) BYTE(0xA9) BYTE(0x0F) BYTE(0xA1) BYTE(0x07) BYTE(0x1F)\n" // pop ss, gs, fs, es, ds
        s += "    BYTE(0x66) BYTE(0x58) BYTE(0x9D) BYTE(0xC3)\n" // pop eax; popf; ret
        s += "    *(.text .text.*)\n  }\n"
        s += "  ASSERT(SIZEOF(.code16) <= 0x10000, \"16-bit code holds at most 64 KiB of code: one real-mode segment\")\n"
        s += "  _end = __kairo_code + SIZEOF(.code16);\n"
        // last, with a load address of its own, so lld gives it a PT_LOAD
        // of its own instead of writing it into the file ahead of .image
        s += "  .bss 0x500 (NOLOAD) : AT(0x500) { __bss_start = .; " + ImageScript::_bss(
            blk,
        ) + " __bss_end = .; }\n"
        s += "  __kairo_stack_top = MIN(" + at + ", 0x7C00);\n"
        s += "  ASSERT(__bss_end + 0x2000 <= __kairo_stack_top, \"16-bit code's zero-initialized statics leave less than 8 KiB of stack under the image\")\n"
        return s + ImageScript::_discard(true)
    }

    // The BIOS enters at 0000:7C00 or 07C0:0000 with the boot drive in DL
    // and nothing else promised. The start code makes CS, DS, ES and SS 0,
    // puts the stack under the sector, keeps DL in __boot_drive, clears
    // .bss, and calls the entry; a return halts. ESP is set whole: 16-bit
    // code from the backend addresses its frame through all 32 bits.
    priv static fn _boot_sector(const entry: string, blk: bool) -> string {
        var s = "ENTRY(__kairo_start)\nSECTIONS {\n  . = 0x7C00;\n  .boot : {\n    __kairo_start = .;\n"
        s += "    BYTE(0xFA)\n"                             // cli
        s += "    BYTE(0xEA) SHORT(__kairo_cs0) SHORT(0)\n" // jmp 0:next
        s += "    __kairo_cs0 = .;\n"
        s += "    BYTE(0x31) BYTE(0xC0)\n" // xor ax, ax
        s += "    BYTE(0x8E) BYTE(0xD8) BYTE(0x8E) BYTE(0xC0) BYTE(0x8E) BYTE(0xD0)\n" // mov ds/es/ss, ax
        s += "    BYTE(0x66) BYTE(0xBC) LONG(0x7C00)\n"        // mov esp, 0x7C00
        s += "    BYTE(0x88) BYTE(0x16) SHORT(__boot_drive)\n" // mov [__boot_drive], dl
        s += "    BYTE(0xFC)\n"                                // cld
        s += "    BYTE(0xBF) SHORT(__bss_start) BYTE(0xB9) SHORT(__bss_end - __bss_start) BYTE(0xF3) BYTE(0xAA)\n" // mov di; mov cx; rep stosb
        s += "    BYTE(0xFB)\n"                                              // sti
        s += "    BYTE(0x66) BYTE(0xE8) LONG(" + entry + " - __kairo_ret)\n" // calll entry
        s += "    __kairo_ret = .;\n"
        s += "    BYTE(0xF4) BYTE(0xEB) BYTE(0xFD)\n" // hlt; jmp back to it
        s += "    __boot_drive = .;\n    BYTE(0)\n"
        s += "    *(.text .text.*) *(.rodata .rodata.*) *(.data .data.*)\n"
        s += ImageScript::_init_array() + "  }\n"
        s += "  ASSERT(. <= 0x7DFE, \"the boot sector's code and data do not fit in 510 bytes\")\n"
        s += "  . = 0x7DFE;\n  .sig : { SHORT(0xAA55) }\n"
        s += "  .bss (NOLOAD) : { __bss_start = .; " + ImageScript::_bss(
            blk,
        ) + " __bss_end = .; }\n"
        return s + ImageScript::_discard()
    }

    // A Multiboot2 loader enters in 32-bit protected mode with the magic in
    // EAX, the information structure's address in EBX and no stack; a
    // Multiboot loader the same way, with its own magic. The start code sets
    // a 16 KiB stack and calls entry(magic, info); a return halts. The
    // Multiboot2 header is the minimal one: magic, i386, length, checksum,
    // and the end tag. The Multiboot header after it asks for the memory
    // map (flags bit 1) and has the loader read the ELF's program headers.
    priv static fn _multiboot2(const entry: string, stack: i32, blk: bool) -> string {
        var s = "ENTRY(__kairo_start)\nSECTIONS {\n  . = 0x100000;\n"
        s += "  .multiboot2 : ALIGN(8) {\n"
        s += "    LONG(0xE85250D6) LONG(0) LONG(24) LONG(0x17ADAF12)\n"
        s += "    SHORT(0) SHORT(0) LONG(8)\n"
        s += "    LONG(0x1BADB002) LONG(0x00000002) LONG(0xE4524FFC)\n  }\n"
        s += "  .text : {\n    __kairo_start = .;\n"
        s += "    BYTE(0xBC) LONG(__stack_top)\n"                 // mov esp, __stack_top
        s += "    BYTE(0x53) BYTE(0x50)\n"                        // push ebx; push eax
        s += "    BYTE(0xE8) LONG(" + entry + " - __kairo_ret)\n" // call entry
        s += "    __kairo_ret = .;\n"
        s += "    BYTE(0xF4) BYTE(0xEB) BYTE(0xFD)\n" // hlt; jmp back to it
        s += "    *(.text .text.*)\n  }\n"
        s += "  .rodata : { *(.rodata .rodata.*) }\n"
        s += "  .data : {\n    *(.data .data.*)\n" + ImageScript::_init_array() + "  }\n"
        s += ImageScript::_tls()
        s += "  .bss : { " + ImageScript::_bss(blk) + " . = ALIGN(16); . += " + ImageScript::_stack(
            stack,
            0x4000,
        ) + "; __stack_top = .; }\n"
        return s + ImageScript::_discard()
    }

    // The sections after a virt image's start code: QEMU's ELF loader
    // clears .bss, and the 64 KiB stack is the end of it.
    priv static fn _virt_rest(stack: i32, blk: bool) -> string {
        var s = "    *(.text .text.*)\n  }\n"
        s += "  .rodata : { *(.rodata .rodata.*) }\n"
        s += "  .data : {\n    *(.data .data.*)\n" + ImageScript::_init_array() + "  }\n"
        s += ImageScript::_tls()
        s += "  .bss : { " + ImageScript::_bss(blk) + " . = ALIGN(16); . += " + ImageScript::_stack(
            stack,
            0x10000,
        ) + "; __stack_top = .; }\n"
        return s + ImageScript::_discard()
    }

    // QEMU enters at EL1 (EL2 with virtualization=on) with no stack, and the
    // FP/SIMD registers trapped (CPACR_EL1.FPEN), which compiled code uses
    // for copies as well as for floating point. The start code allows them,
    // sets the stack and calls entry with x0 as it came (the device tree's
    // address from a loader that passes one, else 0); a return waits for
    // good. The stack's address is a literal the ldr reads.
    priv static fn _virt_aarch64(const entry: string, stack: i32, blk: bool) -> string {
        var s = "ENTRY(__kairo_start)\nSECTIONS {\n  . = 0x40200000;\n"
        s += "  .text : {\n    __kairo_start = .;\n"
        s += "    LONG(0xD5381049) LONG(0xB26C0529) LONG(0xD5181049) LONG(0xD5033FDF)\n" // mrs x9, cpacr_el1; orr x9, #3 << 20; msr; isb
        s += "    LONG(0x580000C9) LONG(0x9100013F)\n" // ldr x9, __stack_top; mov sp, x9
        s += "    LONG(0x94000000 | (((" + entry + " - (__kairo_start + 24)) >> 2) & 0x3FFFFFF))\n" // bl entry
        s += "    LONG(0xD503205F) LONG(0x17FFFFFF) LONG(0)\n" // wfe; b back to it; pad
        s += "    QUAD(__stack_top)\n"
        return s + ImageScript::_virt_rest(stack, blk)
    }

    // An SBI firmware enters in S-mode, a loader with none in M-mode, both
    // with the hart in a0, the device tree's address in a1 and no stack.
    // The start code turns the FPU on (sstatus.FS, which M-mode can write
    // too), sets the stack and calls entry(a0, a1) through a register, so
    // an entry more than 1 MiB away is reached; a return waits for good.
    priv static fn _virt_riscv64(const entry: string, stack: i32, blk: bool) -> string {
        var s = "ENTRY(__kairo_start)\nSECTIONS {\n  . = 0x80200000;\n"
        s += "  .text : {\n    __kairo_start = .;\n"
        s += "    LONG(0x000022B7) LONG(0x1002A073)\n" // lui t0, 2; csrs sstatus, t0
        s += "    LONG(0x00000317) LONG(0x01833103) LONG(0x02033303) LONG(0x000300E7)\n" // auipc t1, 0; ld sp, 24(t1); ld t1, 32(t1); jalr t1
        s += "    LONG(0x10500073) LONG(0xFFDFF06F)\n" // wfi; j back to it
        s += "    QUAD(__stack_top) QUAD(" + entry + ")\n"
        return s + ImageScript::_virt_rest(stack, blk)
    }

    // 64-bit code behind the same two headers. The loader still enters in
    // 32-bit protected mode: the os layer's multiboot64.c (its 32-bit code
    // first in .text, the ELF's entry) maps the low 4 GiB, enters long mode
    // and calls __kairo_entry, which the script points at the entry. QEMU's
    // -kernel refuses a 64-bit ELF, so the Multiboot header also carries
    // the addresses (flags bit 16) a loader reads instead of the program
    // headers: header, load start, load end, .bss end, entry. They hold
    // only if the file's bytes from the header on are the memory image, so
    // every loaded section goes in one PT_LOAD.
    priv static fn _multiboot2_64(const entry: string, blk: bool) -> string {
        var s = "ENTRY(os_mb64_entry)\nPHDRS {\n  image PT_LOAD FLAGS(7);\n  tls PT_TLS;\n}\nSECTIONS {\n  . = 0x100000;\n"
        s += "  .multiboot2 : ALIGN(8) {\n    __kairo_mb_load = .;\n"
        s += "    LONG(0xE85250D6) LONG(0) LONG(24) LONG(0x17ADAF12)\n"
        s += "    SHORT(0) SHORT(0) LONG(8)\n"
        s += "    __kairo_mb1 = .;\n"
        s += "    LONG(0x1BADB002) LONG(0x00010002) LONG(0xE4514FFC)\n"
        s += "    LONG(__kairo_mb1) LONG(__kairo_mb_load) LONG(__kairo_mb_load_end) LONG(__kairo_mb_bss_end) LONG(os_mb64_entry)\n  } :image\n"
        s += "  .text : {\n    KEEP(*(.text.kairo_mb64))\n    *(.text .text.*)\n  } :image\n"
        s += "  .rodata : { *(.rodata .rodata.*) } :image\n"
        s += "  .data : {\n    *(.data .data.*)\n" + ImageScript::_init_array() + "  } :image\n"
        s += "  __kairo_panic_sites : { KEEP(*(__kairo_panic_sites)) } :image\n"
        s += "  .tdata : { *(.tdata .tdata.*) } :image :tls\n  .tbss : { *(.tbss .tbss.*) } :image :tls\n"
        s += "  __kairo_mb_load_end = .;\n"
        s += "  .bss : { " + ImageScript::_bss(blk) + " } :image\n"
        s += "  __kairo_mb_bss_end = .;\n"
        s += "  __kairo_entry = " + entry + ";\n"
        return s + ImageScript::_discard()
    }
}
