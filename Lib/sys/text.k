/// --- The Kairo Project ----------------------------- Lib/sys/text.k --- ///
///
///   sys::text: the byte and text kernels sys itself runs on every path,
///   argument and name: the zero-byte scan, the ASCII runs of the WTF-8 and
///   UTF-16 conversions, and UTF-8 validation. Each is written once, in
///   text_levels.k.in, against the lane vectors, and built once per CPU level;
///   the `cpu` lines pick the level's copy, at compile time where the
///   build's level decides it, else through a slot filled from the running
///   CPU's level (sys::cpu). Every copy gives the same result as the scalar
///   one here, which also serves inputs too short to fill a vector.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// The index of the first `needle` in `hay`, or its size.
//@ cpu x86_64:  v4 | v3 | v1
//@ cpu aarch64: neon
//@ cpu else:    base find_byte_scalar
//@ below 16: find_byte_scalar
prot inline fn find_byte(hay: [const u8;], needle: u8) -> usize

/// Converts the leading run of `src` whose bytes are ASCII and not zero
/// into the UTF-16 units of `dst`, up to `dst`'s size, and returns how many
/// it converted.
//@ cpu x86_64:  v4 | v3 | v1
//@ cpu aarch64: neon
//@ cpu else:    base widen_ascii_scalar
//@ below 16: widen_ascii_scalar
prot inline fn widen_ascii(src: [const u8;], dst: [u16;]) -> usize

/// Converts the leading run of `src` whose units are ASCII and not zero
/// into the bytes of `dst`, up to `dst`'s size, and returns how many it
/// converted.
//@ cpu x86_64:  v4 | v3 | v1
//@ cpu aarch64: neon
//@ cpu else:    base narrow_ascii_scalar
//@ below 16: narrow_ascii_scalar
prot inline fn narrow_ascii(src: [const u16;], dst: [u8;]) -> usize

/// Whether `b` is UTF-8: no overlong form, no surrogate, nothing above
/// U+10FFFF, no sequence cut short or left open at the end. x86-64's
/// baseline has no byte shuffle for the table lookups: it runs the scalar
/// form.
//@ cpu x86_64:  v4 | v3 | v2 | v1 utf8_valid_scalar
//@ cpu aarch64: neon
//@ cpu else:    base utf8_valid_scalar
//@ below 16: utf8_valid_scalar
prot inline fn utf8_valid(b: [const u8;]) -> bool

// --- the scalar forms -------------------------------------------------------

prot inline fn find_byte_scalar(hay: [const u8;], needle: u8) -> usize {
    const n = hay.size()
    for var i: usize = 0; i < n; ++i {
        if hay[i] == needle {
            return i
        }
    }

    return n
}

prot fn widen_ascii_scalar(src: [const u8;], dst: [u16;]) -> usize {
    var n = src.size()
    if dst.size() < n {
        n = dst.size()
    }

    for var i: usize = 0; i < n; ++i {
        const c = src[i]
        if c == 0 || c >= 0x80 {
            return i
        }

        dst[i] = c
    }

    return n
}

prot fn narrow_ascii_scalar(src: [const u16;], dst: [u8;]) -> usize {
    var n = src.size()
    if dst.size() < n {
        n = dst.size()
    }

    for var i: usize = 0; i < n; ++i {
        const c = src[i]
        if c == 0 || c >= 0x80 {
            return i
        }

        dst[i] = c as u8
    }

    return n
}

prot fn utf8_valid_scalar(b: [const u8;]) -> bool {
    const n        = b.size()
    var   i: usize = 0
    while i < n {
        const c = b[i]
        if c < 0x80 {
            ++i
            continue
        }

        // the sequence's length and the range of its second byte (Unicode table 3-7)
        var more: usize = 0
        var lo:   u8    = 0x80
        var hi:   u8    = 0xBF
        match c {
            case 0xC2..=0xDF {
                more = 1
            }
            case 0xE0..=0xEF {
                more = 2
                match c {
                    case 0xE0 {
                        lo = 0xA0
                    } case 0xED {
                        hi = 0x9F
                    }
                    default { }
                }
            }
            case 0xF0..=0xF4 {
                more = 3
                match c {
                    case 0xF0 {
                        lo = 0x90
                    } case 0xF4 {
                        hi = 0x8F
                    }
                    default { }
                }
            }

            default {
                return false
            }
        }

        if n - i <= more {
            return false
        }

        if b[i + 1] < lo || b[i + 1] > hi {
            return false
        }

        for var k: usize = 2; k <= more; ++k {
            if (b[i + k] & 0xC0) != 0x80 {
                return false
            }
        }

        i += more + 1
    }

    return true
}
