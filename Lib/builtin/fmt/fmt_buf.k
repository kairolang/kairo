/// --- The Kairo Project -------------------- Lib/builtin/fmt/fmt_buf.k --- ///
///
///   The f-string builder. FStringLowering compiles an f-string into
///   straight-line calls on one FmtBuf: a capacity computed at compile
///   time, one `text` per run of literal bytes, one `put_*` per hole, one
///   `finish`. Nothing is parsed at run time and nothing is dispatched: the
///   hole's type chose its method at compile time, and its spec arrives as
///   one packed u64, 0 for "defaults".
///
///   The spec word, low bit first (AST/LangItems.k packs it):
///     bits  0..15  width          0 = none
///     bits 16..31  precision + 1  0 = none
///     bits 32..52  fill codepoint 0 = ' '
///     bits 53..54  align          0 = the kind's default, 1 <, 2 >, 3 ^
///     bits 55..56  base           0 = 10, 1 = 16, 2 = 8, 3 = 2; on a float 1 = 'e', 2 = 'f'
///     bits 57..61  flags          1 '+', 2 '#', 4 '0', 8 upper, 16 '?'
///
///   Every writer counts what it writes: a formatter emits ASCII and adds
///   its byte count to cp_len, `text` is told its count, `put_str` copies
///   the source's. No producer scans.
///
///   Written in the core subset the compiler lowers to (if-chains, indexed for,
///   loop); nothing here needs more than that.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "rt/fmt.h"

import alloc_raw::{
    alloc_raw,
    alloc_raw_after_oom,
    free_raw,
    resize_raw,
    resize_raw_after_oom,
}
import base::intrinsics::__builtin_copy
import string::*

/// "00" "01" ... "99": the two ASCII digits of every value below 100.
static const DIGIT_PAIRS: [u8; 200] = [
    48, 48, 48, 49, 48, 50, 48, 51,
    48, 52, 48, 53, 48, 54, 48, 55,
    48, 56, 48, 57, 49, 48, 49, 49,
    49, 50, 49, 51, 49, 52, 49, 53,
    49, 54, 49, 55, 49, 56, 49, 57,
    50, 48, 50, 49, 50, 50, 50, 51,
    50, 52, 50, 53, 50, 54, 50, 55,
    50, 56, 50, 57, 51, 48, 51, 49,
    51, 50, 51, 51, 51, 52, 51, 53,
    51, 54, 51, 55, 51, 56, 51, 57,
    52, 48, 52, 49, 52, 50, 52, 51,
    52, 52, 52, 53, 52, 54, 52, 55,
    52, 56, 52, 57, 53, 48, 53, 49,
    53, 50, 53, 51, 53, 52, 53, 53,
    53, 54, 53, 55, 53, 56, 53, 57,
    54, 48, 54, 49, 54, 50, 54, 51,
    54, 52, 54, 53, 54, 54, 54, 55,
    54, 56, 54, 57, 55, 48, 55, 49,
    55, 50, 55, 51, 55, 52, 55, 53,
    55, 54, 55, 55, 55, 56, 55, 57,
    56, 48, 56, 49, 56, 50, 56, 51,
    56, 52, 56, 53, 56, 54, 56, 55,
    56, 56, 56, 57, 57, 48, 57, 49,
    57, 50, 57, 51, 57, 52, 57, 53,
    57, 54, 57, 55, 57, 56, 57, 57,
]

/// Bytes FmtBuf holds in itself before it spills to the heap, NUL included.
eval FMTBUF_INLINE: usize = 128

/// The buffer an f-string is built in. FStringLowering turns `f"a {x} b"` into one FmtBuf and a
/// call per part (`text`, `put_*`), then `finish()`; users can also keep one to format into
/// repeatedly.
///
/// Up to 127 bytes live inside the object; longer text spills to the heap (from the allocator in
/// effect, the same one `string` uses). Not copyable or movable: `data` points into the object.
///
/// Every `put_*` takes a `spec`, a packed u64 format spec (width, precision, fill, alignment, base,
/// flags; layout in the file header). `0` means defaults.
///
/// \example
/// ```kairo
/// var b = FmtBuf()
/// b.write(f"x = {42}")
/// var s = b.view()
/// ```
pub class FmtBuf {
    /// Pointer to the bytes: the inline storage until the first spill, then the heap block. Null
    /// after `finish()`.
    ///
    /// Raw: it points into this object, or at a block this buffer frees or hands to a `string` by
    /// hand.
    pub var data: unsafe *u8 // inline_ until the first spill, then the heap
    /// Bytes written so far.
    pub var len: usize
    /// Codepoints written so far (what the finished string's `codepoints()` reports).
    pub var cp_len: usize
    /// Usable bytes before the next growth; the block has `cap + 1` bytes for the NUL.
    pub var cap: usize // usable bytes; data has cap + 1 (the NUL)
    /// The inline storage, used until the text outgrows it.
    var inline_: [u8; 128]

    /// Creates a buffer bounded to `cap` bytes, as the lowering does with a compile-time bound.
    ///
    /// Below 128 it uses the inline storage (growing to the heap only if the text outgrows it);
    /// from
    /// 128 up the heap block is allocated now, sized once.
    ///
    /// Inline: every f-string's bound is a constant, so the branch folds at the call site.
    pub inline fn FmtBuf(self, cap: usize) {
        self.len    = 0
        self.cp_len = 0
        if cap < FMTBUF_INLINE {
            self.data = unsafe &self.inline_[0]
            self.cap  = FMTBUF_INLINE - 1
        } else {
            self.data = FmtBuf::block_(cap)
            self.cap  = cap
        }
    }

    /// Creates an empty buffer on its inline storage, for formatting repeatedly (`var b =
    /// FmtBuf()`).
    pub fn FmtBuf(self) {
        self.len    = 0
        self.cp_len = 0
        self.data   = unsafe &self.inline_[0]
        self.cap    = FMTBUF_INLINE - 1
    }

    /// Room for `n` more bytes, so the puts that follow never grow.
    /// Ensures room for `n` more bytes, so the puts that follow do not grow.
    pub inline fn reserve(self, n: usize) {
        self.reserve_(n)
    }

    /// Appends `s` as `{s}` would.
    ///
    /// `b.write(f"...")` never calls this: the lowering writes the f-string's parts straight onto
    /// `b`.
    pub inline fn write(self, const s: string) {
        self.text(s.data(), s.size(), s.codepoints())
    }

    /// data points into the object itself: never copied, never moved. Every
    /// FmtBuf is a statement-local of the lowering or a user local.
    @copy fn FmtBuf(self, const other: Self) = delete
    @move fn FmtBuf(self, other: Self) = delete

    /// A spilled buffer that was never handed over by finish(). Inline: after `finish()` data
    /// is null and the whole body folds away at the call site.
    inline fn op finally(self) {
        if self.spilled_() {
            unsafe {
                FmtBuf::release_(self.data, self.cap)
            }
        }
    }

    // A heap block is laid out as a heap string's: `string::HEAP_HEADER_`
    // bytes, then `cap + 1` bytes of text, aligned as `usize`. `data` points
    // at the text, so finish() hands the block to a string as it stands and
    // the string's destructor frees it.

    /// A new block with room for `cap` bytes of text; its text pointer.
    priv static fn block_(cap: usize) -> unsafe *u8 {
        var        total = string::HEAP_HEADER_ + cap + 1
        var unsafe *p    = alloc_raw(total, alignof usize)
        @unlikely
        if p == &null {
            p = alloc_raw_after_oom(total, alignof usize)
        }

        unsafe {
            return p + string::HEAP_HEADER_
        }
    }

    /// Frees the block whose text pointer is `text` and capacity `cap`.
    priv static inline fn release_(text: unsafe *u8, cap: usize) {
        unsafe {
            free_raw(
                text - string::HEAP_HEADER_,
                string::HEAP_HEADER_ + cap + 1,
                alignof usize,
            )
        }
    }

    priv inline fn spilled_(const self) -> bool {
        return (self.data != &null) && (self.data != unsafe &self.inline_[0])
    }

    // --- the API the lowering calls -----------------------------------------

    /// Appends `n` literal bytes at `p` that encode `cp` codepoints. Both counts are trusted, not
    /// checked (constants at every lowered call site).
    pub inline fn text(self, p: *const u8, n: usize, cp: usize) {
        self.reserve_(n)
        for var i: usize = 0; i < n; ++i {
            self.data[self.len + i] = p[i]
        }

        self.len += n
        self.cp_len += cp
    }

    /// Appends a string hole. With `spec == 0` the string is copied as is; otherwise precision
    /// truncates to that many codepoints, `?` quotes and escapes, and width/fill/alignment pad
    /// (default left-aligned). With `?`, the width counts the quoted text, quotes and escapes
    /// included.
    pub inline fn put_str(self, const s: string, spec: u64) {
        if spec == 0 {
            self.text(s.data(), s.size(), s.codepoints())
            return
        }

        var take_cp = s.codepoints()
        var take_n  = s.size()
        var prec    = FmtBuf::prec_(spec)

        if (prec >= 0) && ((prec as usize) < s.codepoints()) {
            take_cp = prec as usize
            take_n  = FmtBuf::byte_offset_(s.data(), s.size(), take_cp)
        }

        if (FmtBuf::flags_(spec) & 16) != 0 {
            self.quoted_(s.data(), take_n, 34, spec)
            return
        }

        var width       = FmtBuf::width_(spec)
        var pad:  usize = if width > take_cp => width - take_cp else => 0
        var right       = self.pad_open_(pad, spec, 1)

        self.text(s.data(), take_n, take_cp)
        self.pad_(right, FmtBuf::fill_(spec))
    }

    /// Appends `true` or `false`, padded per `spec` (default left-aligned).
    pub inline fn put_bool(self, v: bool, spec: u64) {
        var t = "true"
        var f = "false"
        if v {
            self.ascii_(t.data(), 4, spec, 1)
        } else {
            self.ascii_(f.data(), 5, spec, 1)
        }
    }

    /// Appends one character UTF-8 encoded, padded per `spec` (default left-aligned); `?` writes it
    /// quoted and escaped (`'a'`), and the width counts the quotes and escapes.
    pub fn put_char(self, c: char, spec: u64) {
        var tmp: [u8; 4]
        var n            = FmtBuf::encode_(c, &tmp[0])
        if (FmtBuf::flags_(spec) & 16) != 0 {
            self.quoted_(&tmp[0], n, 39, spec)
            return
        }

        var width       = FmtBuf::width_(spec)
        var pad:  usize = if width > 1 => width - 1 else => 0
        var right       = self.pad_open_(pad, spec, 1)
        self.text(&tmp[0], n, 1)
        self.pad_(right, FmtBuf::fill_(spec))
    }

    /// Appends a `byte` as two hex digits (`ff`, or `FF` when the spec sets the upper flag); `#`
    /// adds `0x` (`0X` when upper). Width, fill and alignment pad as for a number. A byte is
    /// storage, not a number, so there is no decimal form.
    pub fn put_byte(self, b: byte, spec: u64) {
        var v             = b as u8
        var tmp:  [u8; 2]
        var upper         = FmtBuf::upper_(spec)
        tmp[0] = FmtBuf::digit_(v >> 4, upper)
        tmp[1] = FmtBuf::digit_(v & 15, upper)
        var one: u64 = 1         // typed here: `1 << 55` alone is an i32
        var hex      = one << 55 // base field = 1 (hex)
        self.number_(&tmp[0], 2, false, spec | hex)
    }

    /// Appends a `i8` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_i8(self, v: i8, spec: u64) {
        self.int64_(v as u64, v < 0, spec)
    }

    /// Appends a `i16` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_i16(self, v: i16, spec: u64) {
        self.int64_(v as u64, v < 0, spec)
    }

    /// Appends a `i32` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_i32(self, v: i32, spec: u64) {
        self.int64_(v as u64, v < 0, spec)
    }

    /// Appends a `i64` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_i64(self, v: i64, spec: u64) {
        self.int64_(v as u64, v < 0, spec)
    }

    /// Appends a `isize` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_isize(self, v: isize, spec: u64) {
        self.int64_(v as u64, v < 0, spec)
    }

    /// Appends a `u8` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_u8(self, v: u8, spec: u64) {
        self.int64_(v, false, spec)
    }

    /// Appends a `u16` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_u16(self, v: u16, spec: u64) {
        self.int64_(v, false, spec)
    }

    /// Appends a `u32` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_u32(self, v: u32, spec: u64) {
        self.int64_(v, false, spec)
    }

    /// Appends a `u64` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_u64(self, v: u64, spec: u64) {
        self.int64_(v, false, spec)
    }

    /// Appends a `usize` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_usize(self, v: usize, spec: u64) {
        self.int64_(v as u64, false, spec)
    }

    /// Appends a `i128` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_i128(self, v: i128, spec: u64) {
        self.int128_(v as u128, v < 0, spec)
    }

    /// Appends a `u128` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_u128(self, v: u128, spec: u64) {
        self.int128_(v, false, spec)
    }

    /// Appends a `i256` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_i256(self, v: i256, spec: u64) {
        self.int512_(v as u512, v < 0, spec)
    }

    /// Appends a `u256` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_u256(self, v: u256, spec: u64) {
        self.int512_(v as u512, false, spec)
    }

    /// Appends a `i512` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_i512(self, v: i512, spec: u64) {
        self.int512_(v as u512, v < 0, spec)
    }

    /// Appends a `u512` hole in decimal, or in the base the spec selects (`x`, `o`, `b`, with `#`
    /// for a prefix and `+` for a sign). Width, fill, alignment and `0` padding come from `spec`;
    /// numbers default to right-aligned.
    pub inline fn put_u512(self, v: u512, spec: u64) {
        self.int512_(v, false, spec)
    }

    // --- floats --------------------------------------------------------------------
    //
    // One runtime entry per format, never a widened f80: shortest digits are
    // a property of the SOURCE format (rt/fmt.h says why). The sign is read
    // from the value's bytes -- rt/fmt.h prints |v| and ignores it, and
    // `v < 0.0` loses -0.0 and a signed NaN -- through an unsafe *const u8,
    // the one aliasing C++ permits for every type; clang folds the byte
    // loads into one. The byte order is the target's (bitsNN_ below): PowerPC,
    // SystemZ and MIPS are big-endian.
    //
    // The digits are written INTO the buffer, above everything the padded
    // result can reach, and number_ moves them down: no stack buffer, no
    // precision cap, and no reallocation between the write and the move,
    // because float_open_ reserves both and every reserve_ under it is a
    // compare that fails.

    // A put exists only where the target has the type (clang's _Float16, __bf16,
    // __float128, x87 long double): the library is compiled for every target,
    // and a declaration naming a type the target lacks fails the whole build
    // (P700: PowerPC and MIPS have none of f16 / bf16 / f128, SystemZ no bf16
    // or f128, LoongArch no f128). Without the put, formatting that type is a
    // Sema error at the hole, not a C++ one.

    // clang defines __FLT16_MAX__ exactly where _Float16 exists.
    eval if defined!(__FLT16_MAX__) {
        /// Appends an `f16` hole via the runtime formatter (rt/fmt.h), honouring the sign bit of
        /// -0.0 (a NaN prints as nan whatever its sign). Precision, width, fill and alignment come from `spec`; the `e` base selects
        /// exponent form, `E` with the upper flag, and the `f` base fixed notation.
        pub inline fn put_f16(self, v: f16, spec: u64) {
            var bits: u16 = 0
            unsafe { bits = FmtBuf::bits16_((&v) as unsafe *const u8, 0) }
            var cap  = FmtBuf::float_cap_(spec, (((bits >> 10) & 0x1F) as i32) - 15)
            var slot = self.float_open_(spec, cap)
            var n: i32 = 0
            unsafe { n = kairo_rt_fmt_f16(unsafe &self.data[slot], cap, bits, FmtBuf::prec_(spec) as i32, FmtBuf::conv_(spec)) }
            self.number_(&self.data[slot], n as usize, (bits >> 15) != 0, spec)
        }
    }

    // __bf16 has no feature macro in clang 22 (__BFLT16_MAX__ is never
    // predefined), so the arches clang gives it: x86 (SSE2), Arm, AArch64,
    // RISC-V, LoongArch, WebAssembly. Not x86 without SSE2, PowerPC, SystemZ,
    // MIPS or SPARC.
    eval if defined!(__SSE2__) || defined!(__aarch64__) || defined!(__arm__)
         || defined!(__riscv) || defined!(__loongarch__) || defined!(__wasm__) {
        /// Appends an `bf16` hole via the runtime formatter (rt/fmt.h), honouring the sign bit of
        /// -0.0 (a NaN prints as nan whatever its sign). Precision, width, fill and alignment come from `spec`; the `e` base selects
        /// exponent form, `E` with the upper flag, and the `f` base fixed notation.
        pub inline fn put_bf16(self, v: bf16, spec: u64) {
            var bits: u16 = 0
            unsafe { bits = FmtBuf::bits16_((&v) as unsafe *const u8, 0) }
            var cap  = FmtBuf::float_cap_(spec, (((bits >> 7) & 0xFF) as i32) - 127)
            var slot = self.float_open_(spec, cap)
            var n: i32 = 0
            unsafe { n = kairo_rt_fmt_bf16(unsafe &self.data[slot], cap, bits, FmtBuf::prec_(spec) as i32, FmtBuf::conv_(spec)) }
            self.number_(&self.data[slot], n as usize, (bits >> 15) != 0, spec)
        }
    }

    /// Appends an `f32` hole via the runtime formatter (rt/fmt.h), honouring the sign bit of
    /// -0.0 (a NaN prints as nan whatever its sign). Precision, width, fill and alignment come from `spec`; the `e` base selects
    /// exponent form, `E` with the upper flag, and the `f` base fixed notation. With `spec == 0` it writes the shortest round-trip
    /// digits in place.
    pub inline fn put_f32(self, v: f32, spec: u64) {
        var bits: u32 = 0
        unsafe {
            bits = FmtBuf::bits32_((&v) as unsafe *const u8, 0)
        }

        // a NaN prints as "nan" whatever its sign (number_ does the same for a spec)
        var neg = (bits >> 31) != 0 && v == v

        if spec == 0 {
            self.reserve_(32)
            var at = self.len
            if neg {
                self.data[at] = 45
                at += 1
            }

            var n: i32 = 0
            unsafe {
                n = kairo_rt_fmt_f32(
                    unsafe &self.data[at],
                    self.cap - at,
                    v,
                    -1,
                    103,
                )
            }

            self.cp_len += (at - self.len) + (n as usize)
            self.len = at + (n as usize)
            return
        }

        var cap = FmtBuf::float_cap_(spec, (((bits >> 23) & 0xFF) as i32) - 127)
        var slot     = self.float_open_(spec, cap)
        var n:   i32 = 0
        unsafe {
            n = kairo_rt_fmt_f32(
                unsafe &self.data[slot],
                cap,
                v,
                FmtBuf::prec_(spec) as i32,
                FmtBuf::conv_(spec),
            )
        }

        self.number_(&self.data[slot], n as usize, neg, spec)
    }

    /// Appends an `f64` hole via the runtime formatter (rt/fmt.h), honouring the sign bit of
    /// -0.0 (a NaN prints as nan whatever its sign). Precision, width, fill and alignment come from `spec`; the `e` base selects
    /// exponent form, `E` with the upper flag, and the `f` base fixed notation. With `spec == 0` it writes the shortest round-trip
    /// digits in place.
    pub inline fn put_f64(self, v: f64, spec: u64) {
        var bits: u64 = 0
        unsafe {
            bits = FmtBuf::bits64_((&v) as unsafe *const u8, 0)
        }

        // a NaN prints as "nan" whatever its sign (number_ does the same for a spec)
        var neg = (bits >> 63) != 0 && v == v

        if spec == 0 {
            // Shortest f64 text is at most 24 bytes: written in place, no
            // digit slot, no move. rt is handed all the room there is, not
            // the 31 reserved: from 48 bytes of room it writes straight into
            // data instead of through its scratch and a copy.
            self.reserve_(32)
            var at = self.len
            if neg {
                self.data[at] = 45
                at += 1
            }

            var n: i32 = 0
            unsafe {
                n = kairo_rt_fmt_f64(
                    unsafe &self.data[at],
                    self.cap - at,
                    v,
                    -1,
                    103,
                )
            }

            self.cp_len += (at - self.len) + (n as usize)
            self.len = at + (n as usize)
            return
        }

        var cap = FmtBuf::float_cap_(
            spec,
            (((bits >> 52) & 0x7FF) as i32) - 1023,
        )

        var slot     = self.float_open_(spec, cap)
        var n:   i32 = 0
        unsafe {
            n = kairo_rt_fmt_f64(
                unsafe &self.data[slot],
                cap,
                v,
                FmtBuf::prec_(spec) as i32,
                FmtBuf::conv_(spec),
            )
        }

        self.number_(&self.data[slot], n as usize, neg, spec)
    }

    // f80 lowers to C++ `long double`, so a put exists where that is x87
    // extended: x86 but MSVC (binary64) and Android (binary64 on i686,
    // binary128 on x86_64), as TypeResolve's f80 gate (Target
    // long_double_is_x87) decides. clang 22 predefines no __SIZEOF_FLOAT80__
    // and eval if cannot read __LDBL_MANT_DIG__'s value, hence the triple
    // facts. Elsewhere an f80 hole is LiteralTyping's SC081E. Soft float
    // (x86-64 --kernel-mode) has no x87 and no f80.
    eval if (defined!(__x86_64__) || defined!(__i386__)) && !defined!(_MSC_VER) && !defined!(__ANDROID__) && !defined!(__KAIRO_SOFT_FLOAT__) {
        /// Appends an `f80` hole via the runtime formatter (rt/fmt.h), honouring the sign bit of
        /// -0.0 (a NaN prints as nan whatever its sign) (x87 extended: the sign is bit 79). Precision, width, fill and alignment
        /// come from `spec`; the `e` base selects exponent form, `E` with the upper flag,
        /// and the `f` base fixed notation.
        pub inline fn put_f80(self, v: f80, spec: u64) {
            var se: u16 = 0 // sign | exponent
            unsafe { se = FmtBuf::bits16_((&v) as unsafe *const u8, 8) }
            var neg  = (se >> 15) != 0
            var cap  = FmtBuf::float_cap_(spec, ((se & 0x7FFF) as i32) - 16383)
            var slot = self.float_open_(spec, cap)
            var n: i32 = 0
            unsafe { n = kairo_rt_fmt_f80(unsafe &self.data[slot], cap, v, FmtBuf::prec_(spec) as i32, FmtBuf::conv_(spec)) }
            self.number_(&self.data[slot], n as usize, neg, spec)
        }
    }

    // __SIZEOF_FLOAT128__ marks __float128; wasm32 has the type (its long
    // double is binary128) without the macro.
    eval if defined!(__SIZEOF_FLOAT128__) || defined!(__wasm__) {
        /// Appends an `f128` hole via the runtime formatter (rt/fmt.h), honouring the sign bit of
        /// -0.0 (a NaN prints as nan whatever its sign). Precision, width, fill and alignment come from `spec`; the `e` base selects
        /// exponent form, `E` with the upper flag, and the `f` base fixed notation.
        pub inline fn put_f128(self, v: f128, spec: u64) {
            var lo: u64 = 0
            var hi: u64 = 0
            unsafe {
                var unsafe *p = (&v) as unsafe *const u8
                // binary128 in memory: the high half first on a big-endian target.
                eval if defined!(__BIG_ENDIAN__) {
                    hi = FmtBuf::bits64_(p, 0)
                    lo = FmtBuf::bits64_(p, 8)
                } else {
                    lo = FmtBuf::bits64_(p, 0)
                    hi = FmtBuf::bits64_(p, 8)
                }
            }
            var cap  = FmtBuf::float_cap_(spec, (((hi >> 48) & 0x7FFF) as i32) - 16383)
            var slot = self.float_open_(spec, cap)
            var n: i32 = 0
            unsafe { n = kairo_rt_fmt_f128(unsafe &self.data[slot], cap, hi, lo, FmtBuf::prec_(spec) as i32, FmtBuf::conv_(spec)) }
            self.number_(&self.data[slot], n as usize, (hi >> 63) != 0, spec)
        }
    }

    // TODO(rt): f8e4m3 / f8e5m2 wait on ::kairo::rt::* having a C++
    // definition. The f8 entries in rt/fmt.h take the byte. Same shape as
    // the puts above.

    // f256 / f512 exist on every target (library classes), and their text
    // is Kairo's, num/softfloat_text.k, not rt's. Their puts are the
    // classes' own (F256::fmt_put_, called as `v.fmt_put_(&buf, spec)`):
    // a put here would name the type, and so load the four files they are
    // made of into every program (P723). They write through the two below.

    /// The digit slot of a hole whose text a library float writes itself
    /// (num/f256_t.k's fmt_put_): room for the hole's padding and twice
    /// `digits` bytes, and the index where its `digits`-byte text goes, as
    /// float_open_ places rt's. The writer then calls number_at_.
    pub fn number_slot_(self, spec: u64, digits: usize) -> usize {
        var head = FmtBuf::width_(spec) * 4 + 8
        self.reserve_(head + digits + digits)
        return self.len + head + digits
    }

    /// Lays out the `n` bytes of |v| at `slot` (number_slot_) as every
    /// float's: sign, padding, alignment.
    pub fn number_at_(self, slot: usize, n: usize, neg: bool, spec: u64) {
        self.number_(&self.data[slot], n, neg, spec)
    }

    // The integer the bytes at p[off..] hold in the target's byte order, so
    // a float's sign bit is the top bit wherever it sits in memory. Any
    // pointer may be read as bytes; clang turns these into one load. Inline:
    // the inline put_* read a hole's sign through them, and a call would
    // send the value through memory.
    eval if defined!(__BIG_ENDIAN__) {
        priv static inline fn bits16_(p: unsafe *const u8, off: usize) -> u16 {
            return ((p[off] as u16) << 8) | (p[off + 1] as u16)
        }

        priv static inline fn bits32_(p: unsafe *const u8, off: usize) -> u32 {
            return ((p[off] as u32) << 24) | ((p[off + 1] as u32) << 16) | ((p[off + 2] as u32) << 8) | (p[off + 3] as u32)
        }

        priv static inline fn bits64_(p: unsafe *const u8, off: usize) -> u64 {
            return ((FmtBuf::bits32_(p, off) as u64) << 32) | (FmtBuf::bits32_(p, off + 4) as u64)
        }
    } else {
        priv static inline fn bits16_(p: unsafe *const u8, off: usize) -> u16 {
            return (p[off] as u16) | ((p[off + 1] as u16) << 8)
        }

        priv static inline fn bits32_(p: unsafe *const u8, off: usize) -> u32 {
            return (p[off] as u32) | ((p[off + 1] as u32) << 8) | ((p[off + 2] as u32) << 16) | ((p[off + 3] as u32) << 24)
        }

        priv static inline fn bits64_(p: unsafe *const u8, off: usize) -> u64 {
            return (FmtBuf::bits32_(p, off) as u64) | ((FmtBuf::bits32_(p, off + 4) as u64) << 32)
        }
    }

    /// 'g', 'e', 'E' or 'f' for the runtime, from the spec's base and upper bits.
    pub static fn conv_(spec: u64) -> u8 {
        var base = FmtBuf::base_(spec)
        if base == 2 { // f
            return 102
        }

        if base != 1 { // g
            return 103
        }

        var e: u8 = if FmtBuf::upper_(spec) => 69 else => 101 // E e
        return e
    }

    /// Bytes the digits of a value with binary exponent `exp` can take: the precision, the point, an
    /// exponent, and `inf` / `nan` headroom. `f` writes no exponent, so it also has every digit
    /// before the point, or every zero after it.
    priv static fn float_cap_(spec: u64, exp: i32) -> usize {
        var prec       = FmtBuf::prec_(spec)
        var p:   usize = if prec >= 0 => prec as usize else => 0
        var cap        = p + 48
        if FmtBuf::base_(spec) == 2 {
            var mag: i32 = exp
            if mag < 0 {
                mag = 0 - mag
            }

            cap += (mag as usize) * 1233 / 4096 // log10(2)
        }

        return cap
    }

    /// Reserves the padded result AND the digit slot above it; returns the
    /// slot's offset. number_ never moves the buffer after this.
    priv fn float_open_(self, spec: u64, digits: usize) -> usize {
        var head = FmtBuf::width_(spec) * 4 + 8 // sign, prefix, every pad byte at four bytes each
        self.reserve_(head + digits + digits)
        return self.len + head + digits
    }

    /// Appends a pointer hole as `<name> @ 0x<hex>`, or `&null` for address 0.
    ///
    /// ### Parameters
    /// - `addr`: the pointer's address.
    /// - `name`: the pointee's spelling, a constant at the call site.
    /// - `name_len`: byte length of `name`.
    /// - `spec`: width, fill and alignment pad the whole text, right-aligned by default as numbers are;
    ///   fill goes only before and after the text, never inside it.
    ///   Any other part of a spec on an address hole is a compile error (SC036E).
    pub fn put_ptr(self, addr: usize, name: *const u8, name_len: usize, spec: u64) {
        if addr == 0 {
            var s = "&null"
            self.ascii_(s.data(), s.size(), spec, 2)
            return
        }

        var at            = " @ 0x"
        var name_cp       = FmtBuf::cp_count_(name, name_len)
        var width         = FmtBuf::width_(spec)
        var right:  usize = 0
        if width != 0 {
            // pad goes in front, so the hex digits are counted before any is written
            var digits: usize = 1
            var rest          = (addr as u64) >> 4
            while rest != 0 {
                digits += 1
                rest = rest >> 4
            }

            var body       = name_cp + at.codepoints() + digits
            var pad: usize = if width > body => width - body else => 0
            right = self.pad_open_(pad, spec, 2)
        }

        self.text(name, name_len, name_cp)
        self.text(at.data(), at.size(), at.codepoints())
        var one: u64 = 1
        var hex      = one << 55
        self.int64_(addr as u64, false, hex)
        self.pad_(right, FmtBuf::fill_(spec))
    }

    /// Hands the buffer over as an owned `string`, NUL-terminated, and empties this FmtBuf.
    ///
    /// A spilled buffer's heap block becomes the string's block as it stands; inline text is
    /// copied to a block of exactly its length; no text is the empty literal. Afterwards `data`
    /// is null and the buffer may be written again.
    pub inline fn finish(self) -> string {
        var s = string()
        if self.spilled_() {
            unsafe {
                s = string::adopt_(self.data, self.cap, self.len, self.cp_len)
            }
        } else if self.len != 0 {
            unsafe {
                var unsafe *b = FmtBuf::block_(self.len)
                __builtin_copy(b, self.data as unsafe *const u8, self.len)
                s = string::adopt_(b, self.len, self.len, self.cp_len)
            }
        }

        self.data   = &null
        self.len    = 0
        self.cp_len = 0
        self.cap    = 0
        return s
    }

    /// Returns the text so far as a borrowed `string` (capacity 0), without copying.
    ///
    /// Valid until this FmtBuf is written again, cleared or destroyed.
    ///
    /// After `finish()`, before anything is written again, the view is the empty string.
    pub inline fn view(self) -> string {
        @unlikely
        if self.data == &null {
            return string()
        }

        self.data[self.len] = 0
        return string::view_of_(unsafe (self.data as *const u8), self.len)
    }

    /// Empties the buffer, keeping its storage (inline or heap) for reuse.
    pub inline fn clear(self) {
        self.len    = 0
        self.cp_len = 0
    }

    // --- capacity ----------------------------------------------------------------

    priv inline fn reserve_(self, n: usize) {
        if self.len + n > self.cap {
            self.grow_(self.len + n)
        }
    }

    priv fn grow_(self, need: usize) {
        var nc = self.cap * 2
        if nc < need {
            nc = need
        }

        if self.spilled_() {
            var q: unsafe *u8 = &null
            var hd            = string::HEAP_HEADER_
            unsafe {
                q = resize_raw(
                    self.data - hd,
                    hd + self.cap + 1,
                    hd + nc + 1,
                    alignof usize,
                )
            }

            @unlikely
            if q == &null {
                unsafe {
                    q = resize_raw_after_oom(
                        self.data - hd,
                        hd + self.cap + 1,
                        hd + nc + 1,
                        alignof usize,
                    )
                }
            }

            unsafe {
                self.data = q + hd
            }
        } else {
            // First spill (or reuse after finish(), when data is null): copy
            // what inline_ holds into a fresh block.
            var unsafe *h = FmtBuf::block_(nc)
            unsafe {
                if self.data != &null {
                    __builtin_copy(h, &self.inline_[0] as unsafe *u8, self.len)
                }

                self.data = h
            }
        }

        self.cap = nc
    }

    /// One ASCII byte, headroom already reserved.
    priv inline fn byte_(self, b: u8) {
        self.data[self.len] = b
        self.len += 1
        self.cp_len += 1
    }

    /// One codepoint, UTF-8 encoded, headroom already reserved.
    priv fn cp_(self, cp: u32) {
        var tmp: [u8; 4]
        var n            = FmtBuf::encode_(cp, &tmp[0])
        for var i: usize = 0; i < n; ++i {
            self.data[self.len + i] = tmp[i]
        }

        self.len += n
        self.cp_len += 1
    }

    // --- the spec word --------------------------------------------------------------

    priv static fn width_(spec: u64) -> usize {
        return (spec & 0xFFFF) as usize
    }

    pub static fn prec_(spec: u64) -> isize {
        return (((spec >> 16) & 0xFFFF) as isize) - 1
    }

    priv static fn fill_(spec: u64) -> u32 {
        var f = ((spec >> 32) & 0x1FFFFF) as u32
        return if f != 0 => f else => 32
    }

    priv static fn align_(spec: u64) -> u64 {
        return (spec >> 53) & 3
    }

    priv static fn base_(spec: u64) -> u64 {
        return (spec >> 55) & 3
    }

    priv static fn flags_(spec: u64) -> u64 {
        return (spec >> 57) & 31
    }

    /// The upper flag: hex digits and an `e` exponent in capitals.
    priv static inline fn upper_(spec: u64) -> bool {
        return (FmtBuf::flags_(spec) & 8) != 0
    }

    // --- padding ------------------------------------------------------------------------

    /// Writes the left padding for `pad` fill codepoints under the spec's
    /// alignment (`dflt` when unset: 1 left for text, 2 right for numbers)
    /// and returns how many go on the right.
    priv fn pad_open_(self, pad: usize, spec: u64, dflt: u64) -> usize {
        if pad == 0 {
            return 0
        }

        var align = FmtBuf::align_(spec)
        if align == 0 {
            align = dflt
        }

        var left: usize = 0
        if align == 2 {
            left = pad
        } else if align == 3 {
            left = pad / 2
        }

        self.pad_(left, FmtBuf::fill_(spec))
        return pad - left
    }

    priv fn pad_(self, n: usize, fill: u32) {
        if n == 0 {
            return
        }

        if fill < 128 {
            self.reserve_(n)
            for var i: usize = 0; i < n; ++i {
                self.byte_(fill as u8)
            }

            return
        }

        self.reserve_(n * 4)
        for var i: usize = 0; i < n; ++i {
            self.cp_(fill)
        }
    }

    /// ASCII text of a known length with width and alignment applied.
    priv fn ascii_(self, p: *const u8, n: usize, spec: u64, dflt: u64) {
        var width       = FmtBuf::width_(spec)
        var pad:  usize = if width > n => width - n else => 0
        var right       = self.pad_open_(pad, spec, dflt)
        self.text(p, n, n)
        self.pad_(right, FmtBuf::fill_(spec))
    }

    // --- numbers ----------------------------------------------------------------------

    priv static fn digit_(d: u8, upper: bool) -> u8 {
        if d < 10 {
            return 48 + d
        }

        return (if upper => 55 else => 87) + d // 'A' - 10 / 'a' - 10
    }

    /// Sign, `0x`/`0o`/`0b`, zero-padding after them, fill-padding around
    /// them: the one place every number's spec is applied. `p` holds the
    /// digits only.
    priv fn number_(self, p: *const u8, n: usize, neg_in: bool, spec: u64) {
        // Float text only, in either case: a NaN has no sign whatever its bit,
        // and neither it nor an infinity has digits for '0' to pad.
        // No integer text starts with 'n' or 'i'.
        var nan  = n >= 3 && (p[0] | 32) == 110
        var word = nan || (n >= 3 && (p[0] | 32) == 105)
        var neg  = neg_in && !nan
        // `{x}` with no spec: the sign and the digits, one copy, len and
        // cp_len written once (per-byte byte_() stores both on every digit,
        // since the compiler cannot keep fields in registers across stores
        // through data).
        if spec == 0 {
            var at    = self.len
            var total = n + (if neg => 1 else => 0)
            self.reserve_(total)
            if neg {
                self.data[at] = 45
                at += 1
            }

            unsafe {
                __builtin_copy(&self.data[at] as unsafe *u8, p as unsafe *u8, n)
            }

            self.len = at + n
            self.cp_len += total
            return
        }

        var flags    = FmtBuf::flags_(spec)
        var base     = FmtBuf::base_(spec)
        var sign: u8 = 0
        if neg { // '-' '+'
            sign = 45
        } else if (flags & 1) != 0 {
            sign = 43
        }

        var pfx:   usize = if (flags & 2) != 0 => (if base != 0 => 2 else => 0) else => 0
        var body         = n + pfx + (if sign != 0 => 1 else => 0)
        var width        = FmtBuf::width_(spec)
        var pad:   usize = if width > body => width - body else => 0
        var right: usize = 0

        if (flags & 4) != 0 && !word {
            self.reserve_(body + pad)
            if sign != 0 {
                self.byte_(sign)
            }

            if pfx != 0 {
                self.prefix_(base, flags)
            }

            for var k: usize = 0; k < pad; ++k {
                self.byte_(48)
            }
        } else {
            right = self.pad_open_(pad, spec, 2)
            self.reserve_(body)
            if sign != 0 {
                self.byte_(sign)
            }

            if pfx != 0 {
                self.prefix_(base, flags)
            }
        }

        for var k: usize = 0; k < n; ++k {
            self.byte_(p[k])
        }

        self.pad_(right, FmtBuf::fill_(spec))
    }

    priv fn prefix_(self, base: u64, flags: u64) {
        self.byte_(48)
        // Bound first: an argument is typed before the parameter is known, so
        // the literals in an inline `if` would settle as i32.
        var x: u8 = if (flags & 8) != 0 => 88 else => 120 // X x
        if base == 1 {
            self.byte_(x)
        } else if base == 2 {
            self.byte_(111)
        } // o
        else {
            self.byte_(98)
        } // b
    }

    /// Every integer hole of at most 64 bits. Inline: the spec is a constant at every call site,
    /// so `{x}` goes straight to dec64_ and only a hole with a spec calls int64_spec_.
    ///
    /// dec64_ needs room for the widest u64 (21 bytes with a sign), more than the lowering's bound
    /// for a narrow integer (4 bytes for an i8): with less room left, the hole takes
    /// int64_spec_, which reserves exactly its digits, so it never grows the buffer where the
    /// bound said it would fit.
    priv inline fn int64_(self, v: u64, neg: bool, spec: u64) {
        if (spec == 0) && (self.cap - self.len >= 21) {
            self.dec64_(if neg => 0 - v else => v, neg)
        } else {
            self.int64_spec_(v, neg, spec)
        }
    }

    priv fn int64_spec_(self, v: u64, neg: bool, spec: u64) {
        var mag = v
        if neg {
            mag = 0 - mag
        }

        var tmp:  [u8; 72]
        var i:    usize    = 72
        var base           = FmtBuf::base_(spec)
        var upper          = FmtBuf::upper_(spec)
        unsafe {
            // Raw cursors: the digits of a u64 in any of these bases fit
            // the 72 bytes, and a remainder of a division by 100 indexes
            // the pair table in range, neither of which the optimizer can
            // see; indexed, every digit pair would carry four bounds tests.
            var unsafe *t = &tmp[0] as unsafe *u8
            var unsafe *d = &DIGIT_PAIRS[0] as unsafe *const u8
            if base == 0 {
                // Two digits per division, from the pair table.
                while mag >= 100 {
                    var q = mag / 100
                    var r = ((mag - q * 100) * 2) as usize
                    i -= 2
                    t[i]     = d[r]
                    t[i + 1] = d[r + 1]
                    mag      = q
                }

                if mag >= 10 {
                    var r = (mag * 2) as usize
                    i -= 2
                    t[i]     = d[r]
                    t[i + 1] = d[r + 1]
                } else {
                    i -= 1
                    t[i] = (48 + mag) as u8
                }
            } else {
                var shift: u64 = 4
                var mask:  u64 = 15
                if base == 2 {
                    shift = 3
                    mask  = 7
                } else if base == 3 {
                    shift = 1
                    mask  = 1
                }

                loop {
                    i -= 1
                    t[i] = FmtBuf::digit_((mag & mask) as u8, upper)
                    mag  = mag >> shift
                    if mag == 0 {
                        break
                    }
                }
            }
        }

        self.number_(&tmp[i], 72 - i, neg, spec)
    }

    /// `{x}` with no spec on an integer of at most 64 bits, magnitude `mag`: the sign, then rt's
    /// digits written straight into data (no scratch, no copy, no division per digit). The caller
    /// has checked for 21 bytes of room: a sign and the 20 digits of u64::MAX.
    priv inline fn dec64_(self, mag: u64, neg: bool) {
        var at = self.len
        if neg {
            self.data[at] = 45
            at += 1
        }

        var n: i32 = 0
        unsafe {
            n = kairo_rt_fmt_dec_u64(unsafe &self.data[at], mag)
        }

        self.cp_len += (at - self.len) + (n as usize)
        self.len = at + (n as usize)
    }

    priv fn int128_(self, v: u128, neg: bool, spec: u64) {
        var mag = v
        if neg {
            mag = 0 - mag
        }

        var tmp:  [u8; 136]
        var i:    usize     = 136
        var base            = FmtBuf::base_(spec)
        var upper           = FmtBuf::upper_(spec)
        if base == 0 {
            while mag >= 10 {
                var q = mag / 10
                i -= 1
                tmp[i] = (48 + ((mag - q * 10) as u64)) as u8
                mag    = q
            }

            i -= 1
            tmp[i] = (48 + (mag as u64)) as u8
        } else {
            var shift: u32  = 4
            var mask:  u128 = 15
            if base == 2 {
                shift = 3
                mask  = 7
            } else if base == 3 {
                shift = 1
                mask  = 1
            }

            loop {
                i -= 1
                tmp[i] = FmtBuf::digit_((mag & mask) as u8, upper)
                mag    = mag >> shift
                if mag == 0 {
                    break
                }
            }
        }

        self.number_(&tmp[i], 136 - i, neg, spec)
    }

    /// i256 through u512. Division on _BitInt(512) is a library call; this
    /// path is rare and correct, not fast.
    priv fn int512_(self, v: u512, neg: bool, spec: u64) {
        var mag = v
        if neg {
            mag = 0 - mag
        }

        var tmp:  [u8; 520]
        var i:    usize     = 520
        var base            = FmtBuf::base_(spec)
        var upper           = FmtBuf::upper_(spec)
        if base == 0 {
            while mag >= 10 {
                var q = mag / 10
                i -= 1
                tmp[i] = (48 + ((mag - q * 10) as u64)) as u8
                mag    = q
            }

            i -= 1
            tmp[i] = (48 + (mag as u64)) as u8
        } else {
            var shift: u32  = 4
            var mask:  u512 = 15
            if base == 2 {
                shift = 3
                mask  = 7
            } else if base == 3 {
                shift = 1
                mask  = 1
            }

            loop {
                i -= 1
                tmp[i] = FmtBuf::digit_((mag & mask) as u8, upper)
                mag    = mag >> shift
                if mag == 0 {
                    break
                }
            }
        }

        self.number_(&tmp[i], 520 - i, neg, spec)
    }

    // --- text ------------------------------------------------------------------------------

    /// `p[0..n]` between `quote` (34 or 39) with `quote`, `\` and controls escaped. Width pads the quoted
    /// form, in codepoints.
    priv fn quoted_(self, p: *const u8, n: usize, quote: u8, spec: u64) {
        var width = FmtBuf::width_(spec)
        var head  = width * 4            // room for the widest left pad, every fill at four bytes
        var len0  = self.len
        var cp0   = self.cp_len
        self.reserve_(head + n * 4 + 2)
        // The left pad goes first and the quoted length is known only once escaped:
        // write the text above the pad's room, then lay it down after the pad.
        self.len = len0 + head
        self.byte_(quote)
        self.escaped_(p, n, quote)
        self.byte_(quote)
        if width == 0 {
            return
        }

        var qn = self.len - (len0 + head)
        var qc = self.cp_len - cp0
        self.len    = len0
        self.cp_len = cp0
        var pad:  usize = if width > qc => width - qc else => 0
        var right       = self.pad_open_(pad, spec, 1)
        self.text(&self.data[len0 + head], qn, qc)
        self.pad_(right, FmtBuf::fill_(spec))
    }

    priv fn escaped_(self, p: *const u8, n: usize, quote: u8) {
        for var i: usize = 0; i < n; ++i {
            var b = p[i]
            if (b == quote) || (b == 92) {
                self.byte_(92)
                self.byte_(b)
                continue
            }

            if b == 10 { // \n
                self.byte_(92)
                self.byte_(110)
                continue
            }

            if b == 9 { // \t
                self.byte_(92)
                self.byte_(116)
                continue
            }

            if b == 13 { // \r
                self.byte_(92)
                self.byte_(114)
                continue
            }

            if b < 32 {
                self.byte_(92)
                self.byte_(120) // \x
                self.byte_(FmtBuf::digit_(b >> 4, false))
                self.byte_(FmtBuf::digit_(b & 15, false))
                continue
            }

            self.data[self.len] = b
            self.len += 1
            if (b & 0xC0) != 0x80 {
                self.cp_len += 1
            }
        }
    }

    priv static fn cp_count_(p: *const u8, n: usize) -> usize {
        var cp: usize = 0
        for var i: usize = 0; i < n; ++i {
            if (p[i] & 0xC0) != 0x80 {
                cp += 1
            }
        }

        return cp
    }

    /// Byte offset of codepoint `cps` in `p`, or `n`.
    priv static fn byte_offset_(p: *const u8, n: usize, cps: usize) -> usize {
        var seen: usize = 0
        for var i: usize = 0; i < n; ++i {
            if (p[i] & 0xC0) != 0x80 {
                if seen == cps {
                    return i
                }

                seen += 1
            }
        }

        return n
    }

    priv static fn encode_(cp: u32, dst: *u8) -> usize {
        if cp < 0x80 {
            dst[0] = cp as u8
            return 1
        }

        if cp < 0x800 {
            dst[0] = (0xC0 | (cp >> 6)) as u8
            dst[1] = (0x80 | (cp & 0x3F)) as u8
            return 2
        }

        if cp < 0x10000 {
            dst[0] = (0xE0 | (cp >> 12)) as u8
            dst[1] = (0x80 | ((cp >> 6) & 0x3F)) as u8
            dst[2] = (0x80 | (cp & 0x3F)) as u8
            return 3
        }

        dst[0] = (0xF0 | (cp >> 18)) as u8
        dst[1] = (0x80 | ((cp >> 12) & 0x3F)) as u8
        dst[2] = (0x80 | ((cp >> 6) & 0x3F)) as u8
        dst[3] = (0x80 | (cp & 0x3F)) as u8
        return 4
    }
}
