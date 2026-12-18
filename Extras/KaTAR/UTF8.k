/// --- The Kairo Project ----------------------- Extras/KaTAR/UTF8.k ------ ///
///
///   wstring -> UTF-8 string conversion.
///   No <codecvt>, no locale streams.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "string"

// One code point as UTF-8; a lone surrogate gets its own three bytes.
fn push_code_point(out: *[u8], cp: u32) {
    if cp < 0x80 {
        out->push(cp as u8)
    } else if cp < 0x800 {
        out->push((0xC0 | cp >> 6) as u8)
        out->push((0x80 | cp & 0x3F) as u8)
    } else if cp < 0x10000 {
        out->push((0xE0 | cp >> 12) as u8)
        out->push((0x80 | cp >> 6 & 0x3F) as u8)
        out->push((0x80 | cp & 0x3F) as u8)
    } else {
        out->push((0xF0 | cp >> 18) as u8)
        out->push((0x80 | cp >> 12 & 0x3F) as u8)
        out->push((0x80 | cp >> 6 & 0x3F) as u8)
        out->push((0x80 | cp & 0x3F) as u8)
    }
}

pub fn to_utf8(src: *(cxx::std::wstring)) -> string {
    var out: [u8]
    out.reserve(src->size())

    // A 16-bit wchar_t holds a non-BMP name as a high and a low surrogate;
    // the pair is one code point and takes four bytes, never two times three.
    // A surrogate that has no partner is stored as the three bytes it encodes
    // to.
    var high: u32 = 0
    for wc in *src {
        var cp: u32 = (wc as u32)
        if high != 0 {
            if cp >= 0xDC00 && cp <= 0xDFFF {
                push_code_point(
                    &out,
                    0x10000 + ((high - 0xD800) << 10) + (cp - 0xDC00),
                )

                high = 0
                continue
            }

            push_code_point(&out, high)
            high = 0
        }

        if cp >= 0xD800 && cp <= 0xDBFF {
            high = cp
            continue
        }

        push_code_point(&out, cp)
    }

    if high != 0 {
        push_code_point(&out, high)
    }

    // The bytes are the encoder's own, so no UTF-8 check is wanted.
    if out.size() == 0 {
        return string()
    }

    return string::from_bytes_unchecked(const &out[0], out.size())
}
