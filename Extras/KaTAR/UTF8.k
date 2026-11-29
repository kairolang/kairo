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

pub fn to_utf8(src: *(cxx::std::wstring)) -> string {
    var out: [u8]
    out.reserve(src->size())

    for wc in *src {
        var cp: u32 = (wc as u32)
        if cp < 0x80 {
            out.push(cp as u8)
        } else if cp < 0x800 {
            out.push((0xC0 | cp >> 6) as u8)
            out.push((0x80 | cp & 0x3F) as u8)
        } else if cp < 0x10000 {
            out.push((0xE0 | cp >> 12) as u8)
            out.push((0x80 | cp >> 6 & 0x3F) as u8)
            out.push((0x80 | cp & 0x3F) as u8)
        } else {
            out.push((0xF0 | cp >> 18) as u8)
            out.push((0x80 | cp >> 12 & 0x3F) as u8)
            out.push((0x80 | cp >> 6 & 0x3F) as u8)
            out.push((0x80 | cp & 0x3F) as u8)
        }
    }

    // The bytes are the encoder's own, so no UTF-8 check is wanted: a lone
    // surrogate (a 16-bit wchar_t holds non-BMP names as pairs) is stored as
    // the three bytes it encodes to.
    if out.size() == 0 {
        return string()
    }

    return string::from_bytes_unchecked(const &out[0], out.size())
}
