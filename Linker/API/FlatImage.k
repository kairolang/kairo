/// --- The Kairo Project ----------------------------- API/FlatImage.k --- ///
///
///   FlatImage: the raw binary of an --image=flat or boot-sector link, cut
///   from the ELF lld writes for it.
///
///   lld's own raw-binary output makes no program headers, so a program
///   with thread-locals would get no PT_TLS and every TP-relative offset
///   would resolve to 0. The link therefore writes an ELF and the binary is
///   taken from it here: the file contents of every PT_LOAD, at its load
///   address minus the lowest one, the gaps between them zero-filled. The
///   link passes --nmagic, so no PT_LOAD holds the ELF or program headers.
///   What has no file contents (.bss outside the
///   image, .tbss) takes no bytes. Load addresses, not addresses: a 16-bit
///   flat image's code runs at offsets from 0 in a segment of its own and
///   is loaded after the statics (Flavor/Image.k).
///
///   Little-endian ELF32 or ELF64 only: the images are x86's.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import API::FS::LinkFS

const PT_LOAD: u64 = 1

pub class FlatImage {
    priv static fn _rd(const b: [u8], at: u64, n: u64) -> u64 {
        var v: u64 = 0
        for var i: u64 = 0; i < n; ++i {
            v |= (b[(at + i) as usize] as u64) << (i * 8)
        }

        return v
    }

    /// Writes the raw binary of the ELF at `elf` to `out`.
    ///
    /// ### Returns
    /// "" on success, else why the image cannot be cut or written.
    pub static fn convert(const elf: string, const out: string) -> string {
        var e: [u8]
        if !LinkFS::read_bytes(elf, &e) {
            return f"cannot read {elf}"
        }

        var img: [u8]
        var why       = FlatImage::build(e, &img)
        if !why.is_empty() {
            return why
        }

        if !LinkFS::write_bytes(out, img) {
            return f"cannot write {out}"
        }

        return ""
    }

    /// convert() on bytes: `e` is the ELF file, `img` receives the binary.
    pub static fn build(const e: [u8], @inout img: [u8]) -> string {
        var n = e.size() as u64
        if n < 52
            || e[0] != 0x7f
            || e[1] != ('E' as u8)
            || e[2] != ('L' as u8)
            || e[3] != ('F' as u8) {
            return "the linked image is not an ELF file"
        }

        if e[5] != 1 || (e[4] != 1 && e[4] != 2) {
            return "the linked image is not little-endian ELF32 or ELF64"
        }

        // field offsets and widths of the two classes; in a program header
        // p_offset, p_paddr and p_filesz are words 1, 3 and 4 of either
        var w:     u64 = 4
        var at_ph: u64 = 28
        var at_es: u64 = 42
        if e[4] == 2 {
            w     = 8
            at_ph = 32
            at_es = 54
        }

        var phoff = FlatImage::_rd(e, at_ph, w)
        var phsz  = FlatImage::_rd(e, at_es, 2)
        var phnum = FlatImage::_rd(e, at_es + 2, 2)
        if phsz < 5 * w || phoff + phsz * phnum > n {
            return "the program headers lie outside the file"
        }

        // pass 1: the load address range of the contents
        var lo: u64 = 0xFFFFFFFFFFFFFFFF
        var hi: u64 = 0
        for var i: u64 = 0; i < phnum; ++i {
            var ph   = phoff + i * phsz
            var addr = FlatImage::_rd(e, ph + 3 * w, w)
            var size = FlatImage::_rd(e, ph + 4 * w, w)
            if FlatImage::_rd(e, ph, 4) != PT_LOAD || size == 0 {
                continue
            }

            if addr < lo {
                lo = addr
            }

            if addr + size > hi {
                hi = addr + size
            }
        }

        if hi == 0 {
            return ""
        }

        img.resize((hi - lo) as usize, 0)
        // pass 2: each segment's bytes at its place
        for var i: u64 = 0; i < phnum; ++i {
            var ph   = phoff + i * phsz
            var off  = FlatImage::_rd(e, ph + w, w)
            var addr = FlatImage::_rd(e, ph + 3 * w, w)
            var size = FlatImage::_rd(e, ph + 4 * w, w)
            if FlatImage::_rd(e, ph, 4) != PT_LOAD || size == 0 {
                continue
            }

            if off + size > n {
                return "a segment's contents lie outside the file"
            }

            for var j: u64 = 0; j < size; ++j {
                img[(addr - lo + j) as usize] = e[(off + j) as usize]
            }
        }

        return ""
    }
}
