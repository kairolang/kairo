/// --- The Kairo Project ------------------------------ API/EfiImage.k --- ///
///
///   EfiImage: a statically linked position-independent ELF64 image,
///   rewritten as a PE32+ UEFI application.
///
///   LLVM writes COFF objects for x86, Arm and AArch64 only, so a RISC-V or
///   LoongArch UEFI program is linked as ELF (Flavor/UEFI.k) and converted
///   here. The input must be what that link makes:
///
///     - little-endian ELF64, machine RISC-V or LoongArch;
///     - every PT_LOAD starts on a 4096-byte page, at an address at or
///       above 4096 (the first page is the PE headers');
///     - its only dynamic relocations are R_*_RELATIVE in DT_RELA.
///
///   The output keeps every load address as its RVA, with file offsets equal
///   to RVAs (section and file alignment are both 4096):
///
///     headers   DOS stub, PE signature, COFF and PE32+ optional header,
///               section table, in the first page
///     sections  one per PT_LOAD, named by its permissions
///               (.text / .rdata / .data), zero-filled past its file size
///     .reloc    one IMAGE_REL_BASED_DIR64 entry per relative relocation
///
///   The image base is 0, so each relocated word holds the addend, and
///   firmware adds the load address through the base relocation table.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

import API::FS::LinkFS

const EFI_PAGE: u64 = 4096

struct EfiSeg {
    var vaddr:  u64
    var off:    u64
    var filesz: u64
    var memsz:  u64
    var flags:  u32
}

pub class EfiImage {
    priv static fn _rd(const b: [u8], at: u64, n: u64) -> u64 {
        var v: u64 = 0
        for var i: u64 = 0; i < n; ++i {
            v |= (b[(at + i) as usize] as u64) << (i * 8)
        }

        return v
    }

    priv static fn _wr(@inout b: [u8], at: u64, n: u64, v: u64) {
        for var i: u64 = 0; i < n; ++i {
            b[(at + i) as usize] = ((v >> (i * 8)) & 0xff) as u8
        }
    }

    priv static fn _up(v: u64) -> u64 {
        return (v + EFI_PAGE - 1) / EFI_PAGE * EFI_PAGE
    }

    /// The PE machine of an ELF e_machine; 0 for one UEFI has no ELF-linked
    /// binding for.
    pub static fn pe_machine(elf_machine: u64) -> u64 {
        if elf_machine == 243 {
            return 0x5064 // RISC-V 64
        }

        if elf_machine == 258 {
            return 0x6264 // LoongArch 64
        }

        return 0
    }

    /// Converts the ELF image at `elf` to a PE32+ EFI application at `out`.
    ///
    /// ### Returns
    /// "" on success, else why the image cannot be converted or written.
    pub static fn convert(const elf: string, const out: string) -> string {
        var e: [u8]
        if !LinkFS::read_bytes(elf, &e) {
            return f"cannot read {elf}"
        }

        var img: [u8]
        var why       = EfiImage::build(e, &img)
        if !why.is_empty() {
            return why
        }

        if !LinkFS::write_bytes(out, img) {
            return f"cannot write {out}"
        }

        return ""
    }

    /// Rewrites the COFF machine field of the PE file at `path`; false when
    /// the file is not one or cannot be rewritten.
    pub static fn set_machine(const path: string, machine: u16) -> bool {
        var d: [u8]
        if !LinkFS::read_bytes(path, &d) || d.size() < 0x40 {
            return false
        }

        var pe = (d[0x3c] as usize) | ((d[0x3d] as usize) << 8) | ((d[0x3e] as usize) << 16)
        if pe + 6 > d.size() || d[pe] != ('P' as u8) || d[pe + 1] != ('E' as u8) {
            return false
        }

        d[pe + 4] = (machine & 0xff) as u8
        d[pe + 5] = (machine >> 8) as u8
        return LinkFS::write_bytes(path, d)
    }

    /// convert() on bytes: `e` is the ELF file, `img` receives the PE file.
    pub static fn build(const e: [u8], @inout img: [u8]) -> string {
        var n = e.size() as u64
        if n < 64
            || e[0] != 0x7f
            || e[1] != ('E' as u8)
            || e[2] != ('L' as u8)
            || e[3] != ('F' as u8) {
            return "the linked image is not an ELF file"
        }

        if e[4] != 2 || e[5] != 1 {
            return "the linked image is not little-endian ELF64"
        }

        var machine = EfiImage::pe_machine(EfiImage::_rd(e, 18, 2))
        if machine == 0 {
            return f"ELF machine {EfiImage::_rd(e, 18, 2)} has no UEFI binding"
        }

        var entry = EfiImage::_rd(e, 24, 8)
        var phoff = EfiImage::_rd(e, 32, 8)
        var phsz  = EfiImage::_rd(e, 54, 2)
        var phnum = EfiImage::_rd(e, 56, 2)
        if phsz < 56 || phoff + phsz * phnum > n {
            return "the program headers lie outside the file"
        }

        var segs:    [EfiSeg]
        var dyn_off: u64      = 0
        var dyn_sz:  u64      = 0
        var end:     u64      = 0
        for var i: u64 = 0; i < phnum; ++i {
            var ph   = phoff + i * phsz
            var kind = EfiImage::_rd(e, ph, 4)
            var s = EfiSeg {
                vaddr:  EfiImage::_rd(e, ph + 16, 8),
                off:    EfiImage::_rd(e, ph + 8, 8),
                filesz: EfiImage::_rd(e, ph + 32, 8),
                memsz:  EfiImage::_rd(e, ph + 40, 8),
                flags:  EfiImage::_rd(e, ph + 4, 4) as u32,
            }

            if kind == 2 {
                dyn_off = s.off
                dyn_sz  = s.filesz
            }

            if kind != 1 || s.memsz == 0 {
                continue
            }

            if s.vaddr % EFI_PAGE != 0 || s.vaddr < EFI_PAGE || s.vaddr < end {
                return f"the segment at {s.vaddr} does not start on its own page above the headers"
            }

            if s.filesz > s.memsz || s.off + s.filesz > n {
                return f"the segment at {s.vaddr} lies outside the file"
            }

            end = EfiImage::_up(s.vaddr + s.memsz)
            segs.push(s)
        }

        if segs.is_empty() {
            return "the linked image has no loadable segment"
        }

        if (328 as u64) + 40 * (segs.size() as u64 + 1) > EFI_PAGE {
            return "too many segments for one page of PE headers"
        }

        // DT_RELA (7), DT_RELASZ (8); DT_REL (17), DT_JMPREL (23) and
        // DT_RELR (36) would be relocations this reader does not apply.
        var rela:    u64 = 0
        var rela_sz: u64 = 0
        if dyn_off + dyn_sz > n {
            return "the dynamic section lies outside the file"
        }

        for var d: u64 = dyn_off; d + 16 <= dyn_off + dyn_sz; d += 16 {
            var tag = EfiImage::_rd(e, d, 8)
            var val = EfiImage::_rd(e, d + 8, 8)
            if tag == 0 {
                break
            }

            if tag == 7 {
                rela = val
            } else if tag == 8 {
                rela_sz = val
            } else if tag == 17 || tag == 23 || tag == 36 {
                return f"the image has dynamic relocations of a kind (tag {tag}) a UEFI image cannot carry"
            }
        }

        img.clear()
        img.resize(end as usize, 0)
        for *s in segs {
            for var i: u64 = 0; i < s->filesz; ++i {
                img[(s->vaddr + i) as usize] = e[(s->off + i) as usize]
            }
        }

        // The relative relocations, as sorted RVAs; each word gets its
        // addend, the value the word has at image base 0.
        var sites: [u64]
        if rela_sz > 0 {
            if rela < EFI_PAGE || rela + rela_sz > end {
                return "the relocation table lies outside the image"
            }

            for var r: u64 = rela; r + 24 <= rela + rela_sz; r += 24 {
                var at   = EfiImage::_rd(img, r, 8)
                var kind = EfiImage::_rd(img, r + 8, 8) & 0xffffffff
                if kind == 0 {
                    continue
                }

                // R_RISCV_RELATIVE and R_LARCH_RELATIVE are both 3.
                if kind != 3 {
                    return f"relocation type {kind} at {at} needs a symbol; a UEFI image has no dynamic linker (an undefined or preemptible symbol)"
                }

                if at < EFI_PAGE || at + 8 > end {
                    return f"the relocation at {at} lies outside the image"
                }

                EfiImage::_wr(&img, at, 8, EfiImage::_rd(img, r + 16, 8))
                sites.push(at)
            }
        }

        sites.sort()

        // .reloc: per page a block of { page RVA, block size, entries },
        // entry = type 10 (DIR64) << 12 | offset in page, padded with an
        // absolute (0) entry to a multiple of 4 bytes.
        var reloc: [u8]
        var i:     usize = 0
        while i < sites.size() {
            var page = sites[i] / EFI_PAGE * EFI_PAGE
            var j    = i
            while j < sites.size() && sites[j] / EFI_PAGE * EFI_PAGE == page {
                ++j
            }

            var cnt = (j - i) as u64
            var pad = cnt % 2
            var at  = reloc.size() as u64
            reloc.resize((at + 8 + (cnt + pad) * 2) as usize, 0)
            EfiImage::_wr(&reloc, at, 4, page)
            EfiImage::_wr(&reloc, at + 4, 4, 8 + (cnt + pad) * 2)
            for var k: u64 = 0; k < cnt; ++k {
                EfiImage::_wr(
                    &reloc,
                    at + 8 + k * 2,
                    2,
                    (0xa000 as u64) | (sites[i + (k as usize)] - page),
                )
            }

            i = j
        }

        // Firmware expects a .reloc section even with nothing to relocate.
        if reloc.is_empty() {
            reloc.resize(12, 0)
            EfiImage::_wr(&reloc, 4, 4, 12)
        }

        var reloc_rva = end
        var reloc_sz  = reloc.size() as u64
        var total     = reloc_rva + EfiImage::_up(reloc_sz)
        img.resize(total as usize, 0)
        for var k: usize = 0; k < reloc.size(); ++k {
            img[(reloc_rva as usize) + k] = reloc[k]
        }

        // DOS header: "MZ", e_lfanew = 64.
        img[0] = ('M' as u8)
        img[1] = ('Z' as u8)
        EfiImage::_wr(&img, 60, 4, 64)
        // PE signature and COFF header.
        img[64] = ('P' as u8)
        img[65] = ('E' as u8)
        var coff: u64 = 68
        EfiImage::_wr(&img, coff, 2, machine)
        EfiImage::_wr(&img, coff + 2, 2, segs.size() as u64 + 1)
        EfiImage::_wr(&img, coff + 16, 2, 240)
        // executable, line numbers and local symbols stripped, large addresses
        EfiImage::_wr(&img, coff + 18, 2, 0x002e)

        var code_sz: u64 = 0
        var data_sz: u64 = 0
        var code_at: u64 = 0
        for *s in segs {
            if (s->flags & 1) != 0 {
                code_sz += EfiImage::_up(s->memsz)
                if code_at == 0 {
                    code_at = s->vaddr
                }
            } else {
                data_sz += EfiImage::_up(s->memsz)
            }
        }

        var opt = coff + 20
        EfiImage::_wr(&img, opt, 2, 0x20b) // PE32+
        EfiImage::_wr(&img, opt + 4, 4, code_sz)
        EfiImage::_wr(&img, opt + 8, 4, data_sz + EfiImage::_up(reloc_sz))
        EfiImage::_wr(&img, opt + 16, 4, entry)
        EfiImage::_wr(&img, opt + 20, 4, code_at)
        EfiImage::_wr(&img, opt + 24, 8, 0)        // image base
        EfiImage::_wr(&img, opt + 32, 4, EFI_PAGE) // section alignment
        EfiImage::_wr(&img, opt + 36, 4, EFI_PAGE) // file alignment
        EfiImage::_wr(&img, opt + 56, 4, total)    // size of image
        EfiImage::_wr(&img, opt + 60, 4, EFI_PAGE) // size of headers
        EfiImage::_wr(&img, opt + 68, 2, 10)       // EFI application
        EfiImage::_wr(&img, opt + 70, 2, 0x0140)   // dynamic base, NX compatible
        EfiImage::_wr(&img, opt + 72, 8, 0x100000) // stack reserve
        EfiImage::_wr(&img, opt + 80, 8, 0x1000)   // stack commit
        EfiImage::_wr(&img, opt + 88, 8, 0x100000) // heap reserve
        EfiImage::_wr(&img, opt + 96, 8, 0x1000)   // heap commit
        EfiImage::_wr(&img, opt + 108, 4, 16)      // data directories
        EfiImage::_wr(&img, opt + 112 + 5 * 8, 4, reloc_rva)
        EfiImage::_wr(&img, opt + 112 + 5 * 8 + 4, 4, reloc_sz)

        var sh = opt + 240
        for *s in segs {
            var name       = ".rdata"
            var chars: u64 = 0x40000040 // initialized data, read
            if (s->flags & 1) != 0 {
                name  = ".text"
                chars = 0x60000020 // code, execute, read
            } else if (s->flags & 2) != 0 {
                name  = ".data"
                chars = 0xc0000040 // initialized data, read, write
            }

            EfiImage::_section(&img, sh, name, s->memsz, s->vaddr, chars)
            sh += 40
        }

        // initialized data, discardable, read
        EfiImage::_section(&img, sh, ".reloc", reloc_sz, reloc_rva, 0x42000040)
        return ""
    }

    /// One section table row; the raw data is the whole pages at the RVA.
    priv static fn _section(@inout img: [u8],
                            at:         u64,
                            const name: string,
                            size:       u64,
                            rva:        u64,
                            chars:      u64) {
        for var i: usize = 0; i < name.size() && i < 8; ++i {
            img[(at as usize) + i] = name.data()[i]
        }

        EfiImage::_wr(&img, at + 8, 4, size)
        EfiImage::_wr(&img, at + 12, 4, rva)
        EfiImage::_wr(&img, at + 16, 4, EfiImage::_up(size))
        EfiImage::_wr(&img, at + 20, 4, rva)
        EfiImage::_wr(&img, at + 36, 4, chars)
    }
}
